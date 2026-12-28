"""Run from opensandbox with python3 -B -m unittest discover -s tests."""

import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import uuid

import session_sandbox as provision

spec = importlib.util.spec_from_file_location('runner', 'images/pi-attempt.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def fresh():
    return str(uuid.uuid4())


def identities():
    return dict(task_id=fresh(), session_id=fresh(), sandbox_id=fresh(), attempt_id=fresh())


class ProvisionTest(unittest.TestCase):
    def setUp(self):
        self.task, self.session, self.previous = fresh(), fresh(), fresh()
        self.annotations = {'opensandbox.io/session-task': self.task, 'helm.sh/resource-policy': 'keep',
                            provision.WRITER: self.previous, provision.SESSION: self.session,
                            provision.REPO: 'owner/repo'}
        self.claim = {'metadata': {'resourceVersion': '42', 'annotations': self.annotations},
                      'spec': {'storageClassName': 'opensandbox-sessions', 'accessModes': ['ReadWriteOncePod']}}
        self.items = {'pods': [], 'batchsandboxes.sandbox.opensandbox.io': []}
        self.writes = []

        def api(verb, kind, *args):
            if verb == 'patch':
                self.writes.append(json.loads(args[-1]))
            elif kind == 'pvc':
                return self.claim
            else:
                return {'items': self.items[kind]}
        self.enterContext(patch.object(provision, 'kubectl', api))

    def reserve(self):
        return provision.reserve(self.task, 'owner/repo', self.session, self.previous, fresh())

    def test_handoff(self):
        name = self.reserve()
        self.assertEqual(name, 'agent-sessions-' + self.task)
        self.assertEqual(self.writes[0]['metadata']['resourceVersion'], '42')
        manifest = provision.workload(name, identities(), 'owner/repo', 'a' * 40, 'new-api-gpt/demo', 'resume')
        pod = manifest['spec']['template']['spec']
        self.assertFalse(pod['automountServiceAccountToken'])
        self.assertFalse(any('hostPath' in v for v in pod['volumes']))
        self.assertEqual([v['persistentVolumeClaim'] for v in pod['volumes'] if 'persistentVolumeClaim' in v],
                         [{'claimName': name}])
        self.assertNotIn('sessions', [m['name'] for m in pod['initContainers'][0]['volumeMounts']])
        self.assertEqual(pod['containers'][0]['volumeMounts'][-1]['mountPath'], '/mnt/agent-sessions')

    def test_pending_cannot_be_overtaken(self):
        name = self.reserve()
        self.annotations.update(self.writes[-1]['metadata']['annotations'])
        pending = self.annotations[provision.WRITER]
        self.assertTrue(pending.startswith('pending:'))
        self.previous = pending.removeprefix('pending:')
        with self.assertRaises(SystemExit):
            self.reserve()
        provision.confirm(name, self.previous)
        self.assertEqual([op['op'] for op in self.writes[-1]], ['test', 'replace'])
        self.assertEqual(self.writes[-1][0]['value'], pending)
        self.assertEqual(self.writes[-1][1]['value'], self.previous)

    def test_binding(self):
        for args in [(fresh(), self.session, self.previous), (self.task, fresh(), self.previous),
                     (self.task, self.session, fresh()), (self.task, self.session, None)]:
            with self.assertRaises(SystemExit):
                provision.reserve(args[0], 'owner/repo', args[1], args[2], fresh())
        self.claim['spec']['accessModes'] = ['ReadWriteOnce']
        with self.assertRaises(SystemExit):
            self.reserve()
        self.assertEqual(self.writes, [])

    def test_old_writer(self):
        for kind in self.items:
            self.items[kind] = [{'metadata': {'name': self.previous if kind != 'pods' else 'terminating'},
                                 'spec': {'volumes': [{'persistentVolumeClaim': {
                                     'claimName': 'agent-sessions-' + self.task}}]}}]
            with self.assertRaises(SystemExit):
                self.reserve()
            self.items[kind] = []
        self.assertEqual(self.writes, [])


class AttemptTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.ids = identities()
        for var in ('STATE', 'WORK', 'STORE'):
            self.enterContext(patch.object(runner, var, self.root / var))
        runner.STATE.mkdir()
        runner.STORE.mkdir()
        (runner.STATE / 'prompt').write_text('SECRET_prompt')
        self.enterContext(patch.dict(os.environ, {'PATH': f"{self.root}:{os.environ['PATH']}",
                                                 'HOME': str(self.root), 'GIT_CONFIG_NOSYSTEM': '1'}))

    def test_no_fallback(self):
        directory = runner.STORE / 'pi'
        directory.mkdir()
        path = directory / f"test_{self.ids['session_id']}.jsonl"
        with patch.object(subprocess, 'Popen') as popen:
            for data in [None, '', '{', '{"type":"session"}', json.dumps({
                    'type': 'session', 'id': fresh(), 'cwd': str(runner.WORK)})]:
                if data is not None:
                    path.write_text(data)
                with self.assertRaises(ValueError):
                    runner.run_pi(self.ids, 'resume', 'fixture/test')
            popen.assert_not_called()

    def test_interrupted_history(self):
        sid = self.ids['session_id']
        directory = runner.STORE / 'pi'
        directory.mkdir()
        path = directory / f'test_{sid}.jsonl'
        header = dict(type='session', version=3, cwd=str(runner.WORK), id=sid)
        user = dict(type='message', id='a', parentId=None, message={'role': 'user'})
        data = json.dumps(header) + '\n' + json.dumps(user) + '\n'
        path.write_text(data)
        self.assertEqual(runner.native_file(directory, sid), path)
        for entry in [user, dict(user, id='b', parentId='b'), dict(user, id='b', parentId='c'),
                      dict(user, id='b', message={'role': 'assistant'})]:
            path.write_text(data + json.dumps(entry) + '\n')
            with self.assertRaises(ValueError):
                runner.native_file(directory, sid)
        path.write_text(data + '{')
        with self.assertRaises(ValueError):
            runner.run_pi(self.ids, 'init-empty', 'fixture/test')
        with self.assertRaises(ValueError):
            runner.run_pi(self.ids, 'resume', 'fixture/test')
        self.assertEqual(path.read_text(), data + '{')

    def test_zero_without_session_is_not_success(self):
        runner.WORK.mkdir()
        pi = self.root / 'pi'
        pi.write_text('#!/bin/sh\nexit 0\n')
        pi.chmod(0o700)
        self.assertEqual(runner.run_pi(self.ids, 'new', 'fixture/test'), (0, False))
        self.assertEqual(runner.run_pi(self.ids, 'init-empty', 'fixture/test'), (0, False))

    def test_failure_and_redaction(self):
        runner.WORK.mkdir()
        header = {'type': 'session', 'id': self.ids['session_id'], 'cwd': str(runner.WORK)}
        pi = self.root / 'pi'
        pi.write_text('''#!/bin/sh
echo SECRET_stderr >&2
cat <<'EOF'
''' + json.dumps(header) + '''
SECRET_malformed
["SECRET_array"]
{"type":"SECRET_unknown"}
{"type":"tool_execution_start","toolName":"SECRET_name","args":"SECRET_args"}
{"type":"tool_execution_end","toolName":"read","result":"SECRET_result","durationMs":12,"isError":true}
{"type":"message_end","message":{"role":"assistant","content":"SECRET_body","usage":{"input":3,"output":"SECRET_tokens"}}}
EOF
exit 37
''')
        pi.chmod(0o700)
        log = io.StringIO()
        with contextlib.redirect_stdout(log), patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess([], 0)):
            code = runner.attempt(self.ids, 'new', 'owner/repo', 'a' * 40, 'fixture/test')
        self.assertEqual(code, 37)
        self.assertNotIn('SECRET', log.getvalue())
        events = list(map(json.loads, log.getvalue().splitlines()))
        self.assertEqual(events[-1]['exit_code'], 37)
        self.assertEqual(events[-2]['input_tokens'], 3)
        self.assertEqual(events[-3]['duration_ms'], 12)
        self.assertFalse(events[-3]['success'])
        (runner.STATE / 'exit').write_text(str(code))
        self.assertEqual(runner.main(['wait']), 37)

    @unittest.skipUnless(shutil.which('pi'), 'requires pi CLI (tested with 1.12.0)')
    def test_real_pi_loopback(self):
        from http.server import BaseHTTPRequestHandler, HTTPServer
        from threading import Thread

        history = []
        children = []
        popen = subprocess.Popen

        def record_child(argv, **kwargs):
            child = popen(argv, **kwargs)
            if argv[0] == 'pi':
                children.append(child)
            return child

        self.enterContext(patch.object(subprocess, 'Popen', record_child))

        class Fixture(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                history.append(json.loads(self.rfile.read(int(self.headers['Content-Length'])))['messages'])
                if len(history) == 2:
                    # Simulate abrupt worker loss after pi persisted the tool
                    # result, before the provider replies. Only kill our child.
                    children[0].kill()
                    return
                delta = {'role': 'assistant', 'content': 'SECRET_reply'}
                stop = 'stop'
                if len(history) == 1:
                    delta = {'role': 'assistant', 'tool_calls': [{'index': 0, 'id': 'call_1', 'type': 'function',
                             'function': {'name': 'read', 'arguments': '{"path":"marker"}'}}]}
                    stop = 'tool_calls'
                self.send_response(200)
                self.send_header('Content-Type', 'text/event-stream')
                self.end_headers()
                for part, reason in [(delta, None), ({}, stop)]:
                    chunk = {'id': 'fixture', 'object': 'chat.completion.chunk', 'model': 'test',
                             'choices': [{'index': 0, 'delta': part, 'finish_reason': reason}]}
                    self.wfile.write(f'data: {json.dumps(chunk)}\n\n'.encode())
                self.wfile.write(b'data: [DONE]\n\n')

        server = self.enterContext(HTTPServer(('127.0.0.1', 0), Fixture))
        Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        repo = self.root / 'origin'
        subprocess.run(['git', 'init', '-q', str(repo)], check=True)
        (repo / 'marker').write_text('SECRET_tool_result')
        subprocess.run(['git', 'add', 'marker'], cwd=repo, check=True)
        subprocess.run(['git', '-c', 'user.name=test', '-c', 'user.email=test@example.org',
                        'commit', '-qm', 'fixture'], cwd=repo, check=True)
        commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo, text=True).strip()
        os.environ.update(PI_OFFLINE='1', NO_PROXY='127.0.0.1', no_proxy='127.0.0.1',
                          GIT_CONFIG_COUNT='1', GIT_CONFIG_KEY_0=f'url.{repo}.insteadOf',
                          GIT_CONFIG_VALUE_0='https://github.com/owner/repo.git', GIT_ALLOW_PROTOCOL='file')
        logs = []
        for mode in ('new', 'resume'):
            agent = self.root / mode
            agent.mkdir()
            os.environ['PI_CODING_AGENT_DIR'] = str(agent)
            (agent / 'models.json').write_text(json.dumps({'providers': {'fixture': {
                'baseUrl': f'http://127.0.0.1:{server.server_port}/v1', 'api': 'openai-completions',
                'apiKey': 'dummy', 'models': [{'id': 'test'}]}}}))
            if mode == 'resume':
                shutil.rmtree(runner.WORK)
                (runner.STATE / 'prompt').write_text('continue')
                self.ids.update(sandbox_id=fresh(), attempt_id=fresh())
            log = io.StringIO()
            with contextlib.redirect_stdout(log):
                code = runner.attempt(self.ids, mode, 'owner/repo', commit, 'fixture/test')
            self.assertNotIn('SECRET', log.getvalue())
            events = list(map(json.loads, log.getvalue().splitlines()))
            self.assertEqual(code, 137 if mode == 'new' else 0, events[-1])
            self.assertEqual(events[-1]['success'], mode == 'resume')
            logs.extend(events)
        self.assertEqual(len(children), 2)
        self.assertEqual(len(history), 3)
        self.assertIn('SECRET_prompt', json.dumps(history[-1]))
        self.assertIn('SECRET_tool_result', json.dumps(history[-1]))
        self.assertEqual(history[-1][-1]['content'], [{'type': 'text', 'text': 'continue'}])
        self.assertIn('tool_execution_end', [e['event_type'] for e in logs])
        for key, size in [('task_id', 1), ('session_id', 1), ('attempt_id', 2), ('sandbox_id', 2)]:
            self.assertEqual(len({e[key] for e in logs}), size)
