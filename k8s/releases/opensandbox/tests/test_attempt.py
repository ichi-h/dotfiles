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
    def test_image_pins_pi_version(self):
        package = '@earendil-works/pi-coding-agent'
        installed = [word for word in Path('images/Dockerfile').read_text().split() if word.startswith(package)]
        self.assertEqual(installed, [package + '@1.12.0'])

    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.env = dict(PATH=f"{self.root}:{os.environ['PATH']}", HOME=str(self.root),
                        PI_OFFLINE='1', NO_PROXY='127.0.0.1', no_proxy='127.0.0.1',
                        PI_CODING_AGENT_DIR=str(self.root / 'agent'),
                        TASK_ID=fresh(), SESSION_ID=fresh(), OPENSANDBOX_ID=fresh())

    def launch(self, cli=CLI):
        # A file lets the worker emit long transcripts before submit returns.
        self.log = self.enterContext(tempfile.TemporaryFile(mode='w+'))
        # Only the bootstrap child inherits the container log streams.
        server = subprocess.Popen(cli + ['serve', 'fixture/test'], cwd=self.root, env=self.env,
                                  stdout=self.log, stderr=subprocess.PIPE, text=True)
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
        _, err = server.communicate(timeout=5)
        self.assertEqual(err, '')
        self.log.seek(0)
        out = self.log.read()
        events = []
        for line in out.splitlines():
            self.assertTrue(line.startswith('pi-event-v1 '))
            event = json.loads(line.removeprefix('pi-event-v1 '))
            if event['event_type'] not in ('prompt_text', 'answer_text'):
                self.assertNotIn('SECRET', line)
            events.append(event)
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

    def transcript(self, events, kind):
        chunks = [event for event in events if event['event_type'] == kind]
        self.assertTrue(chunks, f'{kind} not recorded')
        self.assertEqual([e['chunk_index'] for e in chunks], list(range(len(chunks))))
        self.assertEqual([e['chunk_end'] for e in chunks], [False] * (len(chunks) - 1) + [True])
        self.assertTrue(all(len(json.dumps(e).encode()) < 16384 for e in chunks))
        return ''.join(e['text'] for e in chunks)

    def test_transcript_preserves_full_text_without_tool_payloads(self):
        prompt = ' 前置き\r\n' + ('😀\t' * 9000) + '\r末尾  \n'
        answer = ' 全文\r\n' + ('😀末尾 ' * 85000) + '\n '
        events = [
            {'type': 'message_update', 'assistantMessageEvent': {'type': 'text_delta', 'delta': 'SECRET_delta'}},
            {'type': 'tool_execution_start', 'toolName': 'read', 'args': 'SECRET_args'},
            {'type': 'tool_execution_end', 'toolName': 'read', 'result': 'SECRET_result'},
            {'type': 'message_end', 'message': {'role': 'assistant', 'stopReason': 'toolUse', 'content': [
                {'type': 'text', 'text': 'SECRET_interim'}, {'type': 'toolCall', 'arguments': 'SECRET_call'}]}},
            {'type': 'message_end', 'message': {'role': 'toolResult', 'content': [{'type': 'text', 'text': 'SECRET_tool'}]}},
            {'type': 'message_end', 'message': {'role': 'assistant', 'stopReason': 'stop', 'content': [
                {'type': 'text', 'text': 'unselected raw body'}, {'type': 'thinking', 'thinking': 'SECRET_thought'}],
                'usage': {'input': 42, 'output': 7}}},
        ]
        events.extend({'type': 'answer_text', 'text': answer[i:i + 1024], 'chunk_index': i // 1024,
                       'chunk_end': i + 1024 >= len(answer)} for i in range(0, len(answer), 1024))
        (self.root / 'events.jsonl').write_text(''.join(json.dumps(e) + '\n' for e in events))
        self.fake('cat > actual-prompt\ncat events.jsonl\n')
        server = self.launch()
        self.submit(0, prompt)
        recorded = self.events(server)
        self.assertEqual((self.root / 'actual-prompt').read_bytes(), prompt.encode())
        self.assertEqual(self.transcript(recorded, 'prompt_text'), prompt)
        self.assertEqual(self.transcript(recorded, 'answer_text'), answer)
        self.assertNotIn('unselected raw body', json.dumps(recorded))
        self.assertNotIn('SECRET', json.dumps(recorded))
        self.assertTrue(recorded[-1]['success'])
        self.assertEqual([e['input_tokens'] for e in recorded if 'input_tokens' in e], [42])

    def fake(self, script):
        pi = self.root / 'pi'
        # Fake only the selected-event pipe; ordinary child stdout is discarded.
        pi.write_text(f'#!{sys.executable}\nimport os\n'
                      'os.dup2(int(os.environ["PI_ATTEMPT_EVENT_FD"]), 1)\n'
                      f'os.execv("/bin/sh", ["sh", "-c", {script!r}])\n')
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

    def test_length_records_available_answer_without_success(self):
        self.fake("""echo '{"type":"message_end","message":{"role":"assistant","stopReason":"length"}}'
echo '{"type":"answer_text","text":"出力上限までの回答","chunk_index":0,"chunk_end":true}'
""")
        server = self.launch()
        self.submit(0)
        events = self.events(server)
        self.assertEqual(self.transcript(events, 'answer_text'), '出力上限までの回答')
        message = next(e for e in events if e['event_type'] == 'message_end')
        self.assertIs(message['usage_known'], False)
        self.assertFalse(any(k.endswith('_tokens') for k in message))
        self.assertFalse(events[-1]['success'])
        self.assertIs(events[-1].get('answer_captured'), True)
        self.assertEqual(events[-1].get('answer_chunk_count'), 1)

    def test_answer_capture_requires_complete_chunk_sequence(self):
        cases = {
            'complete': ([(0, False), (1, True)], True, 2),
            'missing': ([], False, 0),
            'no_terminal': ([(0, False)], False, 1),
            'gap': ([(0, False), (2, True)], False, 2),
            'duplicate_index': ([(0, False), (0, False), (1, True)], False, 3),
            'out_of_order': ([(1, False), (0, False), (2, True)], False, 3),
            'duplicate_terminal': ([(0, True), (1, True)], False, 2),
            'after_terminal': ([(0, True), (1, False)], False, 2),
            'malformed': ([(0, False), (1, 'SECRET'), (1, True)], False, 2),
        }
        message = json.dumps(dict(type='message_end', message=dict(role='assistant', stopReason='stop')))
        script = [f"echo '{message}'", 'case "$(cat)" in']
        for name, (chunks, _, _) in cases.items():
            script += [f"{name}) cat <<'EOF'"]
            script += [json.dumps(dict(type='answer_text', text='answer', chunk_index=index,
                                       chunk_end=end)) for index, end in chunks]
            script += ['EOF', ';;']
        self.fake('\n'.join(script + ['esac', '']))
        server = self.launch()
        for name in cases:
            self.submit(0, name)
        events = self.events(server)
        summaries = [e for e in events if e['event_type'] == 'attempt_end']
        self.assertEqual(len(summaries), len(cases))
        for (name, (_, captured, size)), summary in zip(cases.items(), summaries):
            with self.subTest(name=name):
                chunks = [e for e in events if e['event_type'] == 'answer_text'
                          and e['attempt_id'] == summary['attempt_id']]
                self.assertEqual(len(chunks), size)
                self.assertEqual(summary.get('answer_chunk_count'), len(chunks))
                self.assertIs(summary.get('answer_captured'), captured)
                self.assertIs(summary['success'], True)

    def test_prompt_spool_error_returns_exit_code(self):
        start = ('import runpy, sys; from unittest.mock import patch; '
                 'script = sys.argv.pop(1); '
                 'patch("tempfile.TemporaryFile", side_effect=OSError).start(); '
                 'runpy.run_path(script, run_name="__main__")')
        server = self.launch([sys.executable, '-c', start, CLI[1]])
        self.submit(127, 'x' * 1200000)
        summary = self.events(server)[-1]
        self.assertEqual(summary['exit_code'], 127)
        self.assertIs(summary['answer_captured'], False)
        self.assertEqual(summary['answer_chunk_count'], 0)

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
        self.assertEqual([e['event_type'] for e in events if e['event_type'] != 'prompt_text'],
                         ['attempt_start', 'message_end', 'attempt_end'])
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
        self.assertEqual([e['event_type'] for e in events if e['event_type'] != 'prompt_text'],
                         ['attempt_start', 'turn_start', 'attempt_end'])
        self.assertFalse(events[-1]['success'])

    @unittest.skipUnless(shutil.which('pi'), 'requires pi CLI (tested with 1.12.0)')
    def test_real_pi_loopback(self):
        from http.server import BaseHTTPRequestHandler, HTTPServer
        from threading import Thread

        history = []
        reply = '全文\n' + ('長文😀\t' * 110000)
        limited = '出力上限までの回答'

        class Fixture(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                history.append(json.loads(self.rfile.read(int(self.headers['Content-Length'])))['messages'])
                if len(history) % 2 == 1:
                    delta = {'role': 'assistant', 'tool_calls': [{'index': 0, 'id': 'call_1', 'type': 'function',
                             'function': {'name': 'read', 'arguments': '{"path":"marker"}'}}]}
                    parts, stop = [delta], 'tool_calls'
                else:
                    body, stop = (reply, 'stop') if len(history) == 2 else (limited, 'length')
                    parts = ({'role': 'assistant', 'content': body[i:i + 8192]} for i in range(0, len(body), 8192))
                self.send_response(200)
                self.send_header('Content-Type', 'text/event-stream')
                self.end_headers()
                for part in parts:
                    chunk = {'id': 'fixture', 'object': 'chat.completion.chunk', 'model': 'test',
                             'choices': [{'index': 0, 'delta': part, 'finish_reason': None}]}
                    self.wfile.write(f'data: {json.dumps(chunk)}\n\n'.encode())
                chunk['choices'] = [{'index': 0, 'delta': {}, 'finish_reason': stop}]
                self.wfile.write(f'data: {json.dumps(chunk)}\n\n'.encode())
                if len(history) == 4:
                    chunk['choices'] = []
                    chunk['usage'] = {'prompt_tokens': 123, 'completion_tokens': 45, 'total_tokens': 168}
                    self.wfile.write(f'data: {json.dumps(chunk)}\n\n'.encode())
                self.wfile.write(b'data: [DONE]\n\n')

        server = self.enterContext(HTTPServer(('127.0.0.1', 0), Fixture))
        Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        (self.root / 'marker').write_text('SECRET_tool_result')
        agent = Path(self.env['PI_CODING_AGENT_DIR'])
        agent.mkdir()
        # This synthetic long reply should not trigger a third (compaction) request.
        (agent / 'settings.json').write_text('{"compaction":{"enabled":false}}')
        (agent / 'models.json').write_text(json.dumps({'providers': {'fixture': {
            'baseUrl': f'http://127.0.0.1:{server.server_port}/v1', 'api': 'openai-completions',
            'apiKey': 'dummy', 'models': [{'id': 'test'}]}}}))
        worker = self.launch()
        self.submit(0)
        self.submit(0)
        events = self.events(worker)
        self.assertEqual(len(history), 4)
        first_id = events[0]['attempt_id']
        first = [e for e in events if e['attempt_id'] == first_id]
        second = [e for e in events if e['attempt_id'] != first_id]
        self.assertIn('SECRET_prompt', json.dumps(history[0]))
        self.assertIn('SECRET_tool_result', json.dumps(history[1]))
        self.assertIn('tool_execution_end', [e['event_type'] for e in events])
        self.assertEqual(self.transcript(first, 'prompt_text'), 'SECRET_prompt')
        self.assertEqual(self.transcript(first, 'answer_text'), reply)
        self.assertEqual(self.transcript(second, 'answer_text'), limited)
        self.assertNotIn('SECRET_tool_result', json.dumps(events))
        self.assertTrue(first[-1]['success'])
        self.assertFalse(second[-1]['success'])
        for attempt in (first, second):
            self.assertIs(attempt[-1]['answer_captured'], True)
            self.assertEqual(attempt[-1]['answer_chunk_count'],
                             sum(e['event_type'] == 'answer_text' for e in attempt))
        usage = [{k: v for k, v in e.items() if k.endswith('_tokens') or k == 'usage_known'}
                 for e in events if e['event_type'] == 'message_end']
        self.assertEqual(usage, [{'usage_known': False}] * 3 + [
            {'usage_known': True, 'input_tokens': 123, 'output_tokens': 45,
             'cache_read_tokens': 0, 'cache_write_tokens': 0},
        ])
        self.assertFalse(list(agent.rglob('*.jsonl')))
