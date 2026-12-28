"""Run the deployed remap with a local Vector binary and PyYAML, no cluster."""

import json
from pathlib import Path
import subprocess
import tempfile
import uuid

import yaml

config = yaml.safe_load((Path(__file__).resolve().parents[1] / 'values.yaml').read_text())['customConfig']
loki = config['sinks']['loki_logs']
assert loki['labels'] == {'job': 'vector', 'cluster': 'kubernetes'}
assert loki['inputs'] == ['session_events']
config['sources'] = {'kubernetes_logs': {'type': 'stdin', 'decoding': {'codec': 'json'}}}
config['sinks'] = {'out': {'type': 'console', 'inputs': loki['inputs'], 'encoding': loki['encoding']}}

ids = {k: str(uuid.uuid4()) for k in ('task_id', 'session_id', 'attempt_id', 'sandbox_id')}
event = dict(ids, agent_type='pi', event_type='tool_execution_end', tool_name='read',
             timestamp='2026-12-01T00:00:00+00:00', duration_ms=10, success=True, args='SECRET')
pod = ids['sandbox_id'] + '-0'
path = f'/var/log/pods/opensandbox_{pod}_uid/sandbox/0.log'
meta = {'pod_name': pod, 'pod_namespace': 'opensandbox', 'pod_labels': {'pi-events': 'enabled'}}
ordinary = dict(meta, pod_labels={'other': 'enabled'})


def frame(record):
    return 'pi-event-v1 ' + json.dumps(record)


rows = [
    {'kubernetes': meta, 'message': frame(event), 'extra': 'SECRET'},
    {'kubernetes': meta, 'message': 'SECRET malformed'},
    {'kubernetes': meta, 'message': frame(dict(event, event_type='SECRET'))},
    {'kubernetes': meta, 'message': frame(dict(event, session_id='SECRET'))},
    {'file': path, 'message': frame(dict(event, tool_name='SECRET', success='SECRET',
                                         input_tokens=-1, duration_ms=-1, exit_code=256))},
    {'file': path, 'message': 'pi-event-v1 SECRET malformed'},
    {'file': f'/var/log/containers/{pod}_opensandbox_sandbox-x.log', 'message': 'pi-event-v1 SECRET'},
    {'file': path, 'message': 'unmarked after deletion'},
    {'file': path, 'kubernetes': ordinary, 'message': 'normal sandbox'},
    {'file': '/var/log/pods/default_app_uid/main/0.log', 'message': 'unrelated'},
    {'kubernetes': dict(meta, pod_namespace='default'), 'message': 'different namespace'},
]
with tempfile.TemporaryDirectory() as tmp:
    config['data_dir'] = tmp
    file = Path(tmp) / 'vector.json'
    file.write_text(json.dumps(config))
    result = subprocess.run(['vector', '--config', str(file)], timeout=15, check=True,
                            input=''.join(json.dumps(r) + '\n' for r in rows), text=True, capture_output=True)
    assert 'SECRET' not in result.stdout + result.stderr
    clean, fallback, deleted, normal, unrelated, other = map(json.loads, result.stdout.splitlines())
    assert ids.items() <= clean.items() and clean['success'] and clean['duration_ms'] == 10
    assert clean['tool_name'] == 'read' and 'message' not in clean
    assert ids.items() <= fallback.items()
    assert not {'tool_name', 'success', 'message', 'duration_ms', 'input_tokens', 'exit_code'} & fallback.keys()
    assert deleted['message'] == 'unmarked after deletion'
    assert normal['message'] == 'normal sandbox'
    assert other['message'] == 'different namespace'
    assert unrelated['message'] == 'unrelated'
print('PASS: session allowlist, bad records, metadata fallback, unrelated logs, Loki labels')
