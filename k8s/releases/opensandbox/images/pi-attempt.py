#!/usr/bin/env python3
"""Run ephemeral pi jobs on the bootstrap side of the exec / Pod log boundary."""

import datetime as dt
import json
import os
import socket
import subprocess
import sys
import time
import uuid

MAX_LINE = 1024 * 1024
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



def count(value):
    return type(value) is int and 0 <= value <= 2**53 - 1


def observe(ids, event):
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
        success = msg.get('stopReason') in ('stop', 'toolUse')
        emit(ids, kind, success=success, **fields)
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


def run_pi(ids, model, prompt):
    session = ids['session_id']
    args = ['pi', '-p', '--mode', 'json', '--no-session', '--session-id', session, '--model', model]
    assistant_ok = False
    with subprocess.Popen(args, stdin=prompt, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        for event in records(proc.stdout):
            success = observe(ids, event)
            if success is not None:
                assistant_ok = success
        code = proc.wait()
    # JSON mode may exit zero even when the model failed.
    return (code if code >= 0 else 128 - code), code == 0 and assistant_ok


def attempt(ids, model, prompt):
    start = time.monotonic()
    emit(ids, 'attempt_start')
    try:
        code, success = run_pi(ids, model, prompt)
    except OSError:
        code, success = 127, False
    emit(ids, 'attempt_end', duration_ms=int(1000 * (time.monotonic() - start)),
         success=success, exit_code=code)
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
                # If pi exited early, closing with unread input can reset
                # the connection and mask its real status on the exec side.
                conn.settimeout(5)
                while conn.recv(65536):
                    pass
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
