#!/usr/bin/env python3
"""Trusted operator only. Create one dedicated OpenSandbox 1.3.1 workload."""

import argparse
import datetime as dt
import json
import re
import subprocess
import uuid

NS = 'opensandbox'
PI = '122021578123.dkr.ecr.ap-northeast-1.amazonaws.com/dev-sandbox/pi'
WRITER = 'opensandbox.io/session-writer'
SESSION = 'opensandbox.io/session-id'
REPO = 'opensandbox.io/session-repository'


def kubectl(*args, body=None):
    data = json.dumps(body) if body else None
    return json.loads(subprocess.check_output(
        ['kubectl', '-n', NS, *args, '-o', 'json'], input=data, text=True))


def uuid4(value):
    if str(uuid.UUID(value, version=4)) != value:
        raise ValueError('expected lowercase UUIDv4')
    return value


def reserve(task, repo, session, previous, sandbox):
    # Never accept a user-supplied volume, mount path, or Pod template.
    name = 'agent-sessions-' + task
    claim = kubectl('get', 'pvc', name)
    meta, spec = claim['metadata'], claim['spec']
    annotations = meta['annotations']
    if (meta.get('deletionTimestamp') or meta.get('ownerReferences') or
            annotations.get('opensandbox.io/session-task') != task or
            annotations.get('helm.sh/resource-policy') != 'keep' or
            spec['accessModes'] != ['ReadWriteOncePod'] or
            spec['storageClassName'] != 'opensandbox-sessions'):
        raise SystemExit('not a retained session claim')
    if previous is None:
        if any(key in annotations for key in (WRITER, SESSION, REPO)):
            raise SystemExit('already assigned; use explicit resume')
    elif (annotations.get(WRITER), annotations.get(SESSION), annotations.get(REPO)) != (
            previous, session, repo):
        raise SystemExit('wrong previous sandbox, session or repository')

    # Deletion acceptance is not termination. Include terminating and pending Pods.
    for resource in ('batchsandboxes.sandbox.opensandbox.io', 'pods'):
        for obj in kubectl('get', resource)['items']:
            pod = obj['spec'] if resource == 'pods' else obj['spec'].get('template', {}).get('spec', {})
            if obj['metadata']['name'] == previous or any(
                    v.get('persistentVolumeClaim', {}).get('claimName') == name
                    for v in pod.get('volumes', [])):
                raise SystemExit('previous workload still present')

    # Optimistic lock: two launchers using the same predecessor cannot both win.
    # Never roll back on ambiguous create failures; reconcile the printed ID first.
    patch = {'metadata': {'resourceVersion': meta['resourceVersion'], 'annotations': {
        WRITER: 'pending:' + sandbox, SESSION: session, REPO: repo,
    }}}
    kubectl('patch', 'pvc', name, '--type=merge', '-p', json.dumps(patch))
    return name


def confirm(name, sandbox):
    # A pending writer is never a valid predecessor, even if its CR is not yet
    # visible. Only release this fence after positive acknowledgement of create.
    path = '/metadata/annotations/opensandbox.io~1session-writer'
    patch = [{'op': 'test', 'path': path, 'value': 'pending:' + sandbox},
             {'op': 'replace', 'path': path, 'value': sandbox}]
    kubectl('patch', 'pvc', name, '--type=json', '-p', json.dumps(patch))


def workload(claim, ids, repo, commit, model, mode):
    # Mirror the pinned provider_common.py and base-values.yaml.gotmpl. The
    # lifecycle server looks up dedicated BatchSandboxes by name and id label.
    sandbox = ids['sandbox_id']
    labels = {'opensandbox.io/id': sandbox}
    expires = dt.datetime.now(dt.timezone.utc) + dt.timedelta(seconds=3600)
    binary = {'name': 'opensandbox-bin', 'mountPath': '/opt/opensandbox'}
    env = {'EXECD': '/opt/opensandbox/execd', 'EXECD_INIT': '1', 'OPENSANDBOX_ID': sandbox,
           'TASK_ID': ids['task_id'], 'SESSION_ID': ids['session_id'], 'ATTEMPT_ID': ids['attempt_id']}
    pod = {
        'automountServiceAccountToken': False, 'enableServiceLinks': False, 'restartPolicy': 'Never',
        'nodeSelector': {'role': 'development'}, 'imagePullSecrets': [{'name': 'ecr-pull'}],
        'securityContext': {'seccompProfile': {'type': 'RuntimeDefault'}, 'fsGroup': 1000},
        'volumes': [
            {'name': 'opensandbox-bin', 'emptyDir': {}},
            {'name': 'github-gateway-ca', 'configMap': {'name': 'github-gateway-ca'}},
            {'name': 'sessions', 'persistentVolumeClaim': {'claimName': claim}},
        ],
        'initContainers': [{
            'name': 'execd-installer', 'image': 'opensandbox/execd:release-1.3.1',
            'command': ['/bin/sh', '-ec', 'cp ./execd ./bootstrap.sh /opt/opensandbox/ && '
                        'chmod +x /opt/opensandbox/execd /opt/opensandbox/bootstrap.sh && '
                        'cp /usr/local/bin/bwrap /usr/local/libexec/opensandbox-session-gate '
                        '/usr/local/libexec/opensandbox-launcher /opt/opensandbox/ && '
                        'chmod 0555 /opt/opensandbox/bwrap /opt/opensandbox/opensandbox-*'],
            'volumeMounts': [binary],
        }],
        'containers': [{
            'name': 'sandbox', 'image': PI, 'imagePullPolicy': 'Always',
            'command': ['/opt/opensandbox/bootstrap.sh', '/bin/bash', '-c',
                        'exec /usr/local/bin/pi-attempt "$@"', 'pi-attempt',
                        mode, repo, commit, model],
            'env': [{'name': k, 'value': v} for k, v in env.items()],
            'resources': {'limits': {'cpu': '2', 'memory': '4Gi'}},
            'volumeMounts': [binary, {'name': 'github-gateway-ca', 'mountPath': '/etc/github-gateway',
                                      'readOnly': True},
                             {'name': 'sessions', 'mountPath': '/mnt/agent-sessions'}],
        }],
    }
    return {
        'apiVersion': 'sandbox.opensandbox.io/v1alpha1', 'kind': 'BatchSandbox',
        'metadata': {'name': sandbox, 'namespace': NS, 'labels': labels},
        'spec': {'replicas': 1, 'podNamePrefix': 'pi-attempt', 'expireTime': expires.isoformat(),
                 'template': {'metadata': {'labels': labels}, 'spec': pod}},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('task', type=uuid4)
    parser.add_argument('repository', help='GitHub owner/repo')
    parser.add_argument('commit', help='pushed full Git SHA')
    parser.add_argument('model', help='new-api-gpt/ID or new-api-openrouter/ID')
    handoff = parser.add_mutually_exclusive_group()
    for option in ('--resume', '--init-empty'):
        handoff.add_argument(option, type=uuid4, nargs=2, metavar=('SESSION_ID', 'PREVIOUS_SANDBOX_ID'))
    args = parser.parse_args()
    if not re.fullmatch(r'[\w-]+/[\w-][\w.-]*', args.repository, re.ASCII):
        parser.error('invalid repository')
    if not re.fullmatch('[a-f0-9]{40}', args.commit):
        parser.error('invalid commit')
    if not re.fullmatch(r'new-api-(gpt|openrouter)/[\w./:-]+', args.model, re.ASCII):
        parser.error('invalid model')
    mode = 'resume' if args.resume else 'init-empty' if args.init_empty else 'new'
    session, previous = args.resume or args.init_empty or (str(uuid.uuid4()), None)
    ids = dict(task_id=args.task, session_id=session, sandbox_id=str(uuid.uuid4()),
               attempt_id=str(uuid.uuid4()))
    print(json.dumps(ids), flush=True)
    claim = reserve(args.task, args.repository, session, previous, ids['sandbox_id'])
    manifest = workload(claim, ids, args.repository, args.commit, args.model, mode)
    kubectl('create', '-f', '-', body=manifest)
    confirm(claim, ids['sandbox_id'])


if __name__ == '__main__':
    main()
