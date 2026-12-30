#!/usr/bin/env python3
"""Run ephemeral pi jobs on the bootstrap side of the exec / Pod log boundary."""

import datetime as dt
import io
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import uuid

MAX_LINE = 16 * 1024
EXTENSION = Path(__file__).resolve().with_name('pi-attempt-events.mjs')
EVENT_FD = 'PI_ATTEMPT_EVENT_FD'
# Even after JSON escaping, a chunk plus metadata fits in a 16 KiB CRI line.
TEXT_CHARS = 1024
SOCKET = '.pi-attempt.sock'
TOOLS = ('bash', 'read', 'write', 'edit', 'grep', 'find', 'ls', 'subagent')


def identifier(value):
    parsed = uuid.UUID(value)
    if parsed.version != 4 or str(parsed) != value:
        raise ValueError('expected canonical UUIDv4')
    return value


def emit(ids, event, **fields):
    record = {**ids, 'timestamp': dt.datetime.now(dt.timezone.utc).isoformat(),
              'agent_type': 'pi', 'event_type': event, **fields}
    print('pi-event-v1', json.dumps(record), flush=True)


def emit_text(ids, kind, chunks):
    chunks = iter(chunks)
    current = next(chunks, '')
    index = 0
    for index, following in enumerate(chunks, start=1):
        emit(ids, kind, text=current, chunk_index=index - 1, chunk_end=False)
        current = following
    emit(ids, kind, text=current, chunk_index=index, chunk_end=True)


def count(value):
    return type(value) is int and 0 <= value <= 2**53 - 1


class AnswerCapture:
    def __init__(self):
        self.chunk_count = 0
        self.valid = True
        self.ended = False

    def observe(self, ids, event):
        text, index, end = event.get('text'), event.get('chunk_index'), event.get('chunk_end')
        if not (isinstance(text, str) and len(text) <= TEXT_CHARS and count(index) and type(end) is bool):
            self.valid = False
            return
        if self.ended or index != self.chunk_count:
            self.valid = False
        # Strict UTF-8 JSON consumers cannot read lone UTF-16 surrogates.
        text = text.encode('utf-16', 'surrogatepass').decode('utf-16', 'replace')
        emit(ids, 'answer_text', text=text, chunk_index=index, chunk_end=end)
        self.chunk_count += 1
        self.ended |= end


def observe(ids, event, answer):
    kind = event.get('type')
    if kind in ('agent_start', 'agent_end', 'turn_start', 'turn_end'):
        emit(ids, kind)
    elif kind in ('tool_execution_start', 'tool_execution_end'):
        fields = {}
        if event.get('toolName') in TOOLS:
            fields['tool_name'] = event['toolName']
        if kind == 'tool_execution_end':
            if type(event.get('isError')) is bool:
                fields['success'] = not event['isError']
            if count(event.get('durationMs')):
                fields['duration_ms'] = event['durationMs']
        emit(ids, kind, **fields)
    elif kind == 'answer_text':
        answer.observe(ids, event)
    elif kind == 'message_end':
        msg = event.get('message')
        if not isinstance(msg, dict) or msg.get('role') != 'assistant':
            return
        usage = msg.get('usage')
        fields = {}
        if isinstance(usage, dict):
            for key, name in [('input', 'input_tokens'), ('output', 'output_tokens'),
                              ('cacheRead', 'cache_read_tokens'), ('cacheWrite', 'cache_write_tokens')]:
                if count(usage.get(key)):
                    fields[name] = usage[key]
        # Pi normalizes missing provider usage to all zeros.
        usage_known = any(fields.values())
        success = msg.get('stopReason') in ('stop', 'toolUse')
        emit(ids, kind, success=success, usage_known=usage_known, **(fields if usage_known else {}))
        return msg.get('stopReason') == 'stop'  # toolUse needs another turn.


def invalid_number(_):
    raise ValueError('invalid JSON number')


def records(stream):
    while raw := stream.readline(MAX_LINE):
        if not raw.endswith(b'\n'):
            # Drain the entire oversized line, never parse its tail as an event.
            while raw and not raw.endswith(b'\n'):
                raw = stream.readline(MAX_LINE)
            continue
        try:
            event = json.loads(raw.decode('utf-8'), parse_constant=invalid_number)
        except (ValueError, RecursionError):
            continue
        if isinstance(event, dict):
            yield event


def run_pi(ids, model, prompt, answer):
    session = ids['session_id']
    # Node opens the dedicated pipe close-on-exec; ordinary CLI output is discarded.
    args = ['pi', '-p', '--mode', 'json', '--no-session', '--session-id', session,
            '--model', model, '--extension', str(EXTENSION)]
    assistant_ok = False
    read_fd, write_fd = os.pipe()
    with os.fdopen(read_fd, 'rb') as events:
        try:
            proc = subprocess.Popen(args, stdin=prompt, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                    pass_fds=(write_fd,), env={**os.environ, EVENT_FD: str(write_fd)})
        finally:
            os.close(write_fd)  # EOF must reflect the Pi child, not this process.
        with proc:
            for event in records(events):
                success = observe(ids, event, answer)
                if success is not None:
                    assistant_ok = success
            code = proc.wait()
    # JSON mode may exit zero even when the model failed.
    return (code if code >= 0 else 128 - code), code == 0 and assistant_ok


def drain_prompt(conn):
    # An early spool error can leave bytes queued. Drain through EOF with a
    # total deadline so closing the socket does not normally reset its peer.
    deadline = time.monotonic() + 5
    try:
        while (left := deadline - time.monotonic()) > 0:
            conn.settimeout(left)
            if not conn.recv(65536):
                break
    except OSError:
        pass


def attempt(ids, model, prompt):
    start = time.monotonic()
    answer = AnswerCapture()
    emit(ids, 'attempt_start')
    try:
        # Spool the exact stdin bytes in an anonymous file. Log just its UTF-8
        # text (without newline translation), then give pi the original bytes.
        with tempfile.TemporaryFile() as spool, prompt.makefile('rb') as source:
            shutil.copyfileobj(source, spool)
            spool.seek(0)
            reader = io.TextIOWrapper(spool, encoding='utf-8', errors='replace', newline='')
            try:
                emit_text(ids, 'prompt_text', iter(lambda: reader.read(TEXT_CHARS), ''))
            finally:
                reader.detach()
            spool.seek(0)
            code, success = run_pi(ids, model, spool, answer)
    except OSError:
        drain_prompt(prompt)
        code, success = 127, False
    emit(ids, 'attempt_end', duration_ms=int(1000 * (time.monotonic() - start)),
         success=success, exit_code=code, answer_captured=answer.valid and answer.ended,
         answer_chunk_count=answer.chunk_count)
    return code


def serve(sock, model):
    sandbox = identifier(os.environ['OPENSANDBOX_ID'])
    task = identifier(os.environ.get('TASK_ID', str(uuid.uuid4())))
    session = identifier(os.environ.get('SESSION_ID', str(uuid.uuid4())))
    sock.bind(SOCKET)
    sock.listen()
    while True:
        conn, _ = sock.accept()
        with conn:
            ids = dict(task_id=task, session_id=session, sandbox_id=sandbox, attempt_id=str(uuid.uuid4()))
            code = attempt(ids, model, conn)
            try:
                conn.sendall(bytes([code]))
            except OSError:
                pass  # The exec client can disconnect before pi finishes.


def main(args):
    os.umask(0o077)
    with socket.socket(socket.AF_UNIX) as sock:
        if len(args) == 2 and args[0] == 'serve' and args[1] and not args[1].startswith('-'):
            serve(sock, args[1])
        if args == ['submit']:
            sock.connect(SOCKET)
            while chunk := sys.stdin.buffer.read(65536):
                sock.sendall(chunk)
            sock.shutdown(socket.SHUT_WR)
            return sock.recv(1)[0]
    return 64


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception:
        sys.exit(70)  # Never send a traceback to container logs.
