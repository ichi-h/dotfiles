"""Run from opensandbox with python3 -B -m unittest discover -s tests."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

CLI = [sys.executable, str(Path('images/pi-attempt.py').resolve())]


def fresh():
    return str(uuid.uuid4())


class AttemptTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.env = dict(PATH=f"{self.root}:{os.environ['PATH']}", HOME=str(self.root),
                        PI_OFFLINE='1', NO_PROXY='127.0.0.1', no_proxy='127.0.0.1',
                        PI_CODING_AGENT_DIR=str(self.root / 'agent'),
                        TASK_ID=fresh(), SESSION_ID=fresh(), OPENSANDBOX_ID=fresh())

    def launch(self):
        # Only the bootstrap child inherits the container log streams.
        server = subprocess.Popen(CLI + ['serve', 'fixture/test'], cwd=self.root, env=self.env,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.addCleanup(self.stop, server)
        for _ in range(200):
            if (self.root / '.pi-attempt.sock').is_socket():
                break
            if server.poll() is not None:
                self.fail(f'bootstrap exited early: {server.returncode}')
            time.sleep(.01)
        return server

    def stop(self, server):
        if server.poll() is None:
            server.terminate()
        server.communicate(timeout=5)

    def submit(self, expected, prompt='SECRET_prompt'):
        result = subprocess.run(CLI + ['submit'], input=prompt, cwd=self.root, env=self.env,
                                capture_output=True, timeout=15, text=True)
        self.assertEqual(result.returncode, expected)
        self.assertEqual(result.stdout + result.stderr, '')

    def events(self, server):
        server.terminate()
        out, err = server.communicate(timeout=5)
        self.assertEqual(err, '')
        self.assertNotIn('SECRET', out)
        events = []
        for line in out.splitlines():
            self.assertTrue(line.startswith('pi-event-v1 '))
            events.append(json.loads(line.removeprefix('pi-event-v1 ')))
        self.assertEqual(events[0]['event_type'], 'attempt_start')
        self.assertEqual(events[-1]['event_type'], 'attempt_end')
        for event in events:
            self.assertEqual(event['agent_type'], 'pi')
            self.assertEqual(event['sandbox_id'], self.env['OPENSANDBOX_ID'])
            for key in ('task_id', 'session_id', 'attempt_id'):
                self.assertEqual(uuid.UUID(event[key]).version, 4)
                if key.upper() in self.env:
                    self.assertEqual(event[key], self.env[key.upper()])
        return events

    def fake(self, script):
        pi = self.root / 'pi'
        pi.write_text('#!/bin/sh\n' + script)
        pi.chmod(0o700)

    def test_failure_and_redaction(self):
        self.fake('''echo SECRET_stderr >&2
cat <<EOF
{"type":"session","id":"$SESSION_ID"}
SECRET_malformed
["SECRET_array"]
{"type":"SECRET_unknown"}
{"type":"tool_execution_start","toolName":"SECRET_name","args":"SECRET_args"}
{"type":"tool_execution_end","toolName":"read","result":"SECRET_result","durationMs":12,"isError":true}
{"type":"message_end","message":{"role":"assistant","content":"SECRET_body","usage":{"input":3,"output":"SECRET_tokens"}}}
EOF
exit 37
''')
        server = self.launch()
        self.submit(37)
        events = self.events(server)
        self.assertEqual(len({e['attempt_id'] for e in events}), 1)
        self.assertEqual(events[-1]['exit_code'], 37)
        self.assertFalse(events[-1]['success'])
        self.assertEqual(events[-2]['input_tokens'], 3)
        self.assertEqual(events[-3]['duration_ms'], 12)
        self.assertFalse(events[-3]['success'])

    def test_exit_before_reading_large_prompt(self):
        self.fake('exit 37')
        server = self.launch()
        self.submit(37, 'SECRET' * 200000)
        self.assertEqual(self.events(server)[-1]['exit_code'], 37)

    def test_fresh_ids_and_signal(self):
        del self.env['TASK_ID'], self.env['SESSION_ID']
        self.fake('kill -TERM $$')
        server = self.launch()
        self.submit(143)
        self.submit(143)
        events = self.events(server)
        self.assertEqual([e['exit_code'] for e in events if 'exit_code' in e], [143, 143])
        for key, size in [('task_id', 1), ('session_id', 1), ('attempt_id', 2), ('sandbox_id', 1)]:
            self.assertEqual(len({e[key] for e in events}), size)

    def test_reject_invalid_ids_without_echo(self):
        for key in ['TASK_ID', 'SESSION_ID', 'OPENSANDBOX_ID']:
            result = subprocess.run(CLI + ['serve', 'fixture/test'], cwd=self.root,
                                    env={**self.env, key: 'SECRET'}, capture_output=True, timeout=3)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout + result.stderr, b'')

    def test_nonstandard_json_and_zero_model_failure(self):
        self.fake('''cat <<EOF
{"type":"agent_start","extra":NaN}
{"type":"message_end","message":{"role":"assistant","stopReason":"error","errorMessage":"SECRET"}}
EOF
''')
        server = self.launch()
        self.submit(0)
        events = self.events(server)
        self.assertEqual([e['event_type'] for e in events], ['attempt_start', 'message_end', 'attempt_end'])
        self.assertFalse(events[-1]['success'])

    def test_unfinished_tool_call_does_not_mean_success(self):
        event = {'type': 'message_end', 'message': {'role': 'assistant', 'stopReason': 'toolUse'}}
        self.fake(f"echo '{json.dumps(event)}'")
        server = self.launch()
        self.submit(0)
        self.assertFalse(self.events(server)[-1]['success'])

    def test_oversize_record(self):
        self.fake("""python3 -c 'import json; print(json.dumps(dict(type="agent_start", data="x" * 2000000)))'
echo '{"type":"turn_start"}'
""")
        server = self.launch()
        self.submit(0)
        events = self.events(server)
        self.assertEqual([e['event_type'] for e in events], ['attempt_start', 'turn_start', 'attempt_end'])
        self.assertFalse(events[-1]['success'])

    @unittest.skipUnless(shutil.which('pi'), 'requires pi CLI (tested with 1.12.0)')
    def test_real_pi_loopback(self):
        from http.server import BaseHTTPRequestHandler, HTTPServer
        from threading import Thread

        history = []
        class Fixture(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                history.append(json.loads(self.rfile.read(int(self.headers['Content-Length'])))['messages'])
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
        (self.root / 'marker').write_text('SECRET_tool_result')
        agent = Path(self.env['PI_CODING_AGENT_DIR'])
        agent.mkdir()
        (agent / 'models.json').write_text(json.dumps({'providers': {'fixture': {
            'baseUrl': f'http://127.0.0.1:{server.server_port}/v1', 'api': 'openai-completions',
            'apiKey': 'dummy', 'models': [{'id': 'test'}]}}}))
        worker = self.launch()
        self.submit(0)
        events = self.events(worker)
        self.assertEqual(len(history), 2)
        self.assertIn('SECRET_prompt', json.dumps(history[0]))
        self.assertIn('SECRET_tool_result', json.dumps(history[1]))
        self.assertIn('tool_execution_end', [e['event_type'] for e in events])
        self.assertTrue(events[-1]['success'])
        self.assertFalse(list(agent.rglob('*.jsonl')))
