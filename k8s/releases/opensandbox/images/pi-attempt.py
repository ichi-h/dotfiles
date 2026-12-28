#!/usr/bin/env python3
"""One pi invocation per sandbox. Only the bootstrap child writes Pod events."""

import datetime as dt
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import uuid

STATE = Path('/workspace/.attempt')
WORK = Path('/workspace/repo')
STORE = Path('/mnt/agent-sessions')
TOOLS = ('bash', 'read', 'write', 'edit', 'grep', 'find', 'ls', 'subagent')


def identity():
    return {key: str(uuid.UUID(os.environ[var])) for key, var in (
        ('task_id', 'TASK_ID'), ('session_id', 'SESSION_ID'),
        ('attempt_id', 'ATTEMPT_ID'), ('sandbox_id', 'OPENSANDBOX_ID'))}


def emit(ids, event, **fields):
    print(json.dumps({**ids, 'timestamp': dt.datetime.now(dt.timezone.utc).isoformat(),
                      'agent_type': 'pi', 'event_type': event, **fields}), flush=True)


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
        return success


def header_matches(header, session):
    return (isinstance(header, dict) and header.get('type') == 'session'
            and header.get('id') == session and header.get('cwd') == str(WORK))


def native_file(directory, session):
    # pi accepts prefixes and can create a missing --session file. Never let
    # it resolve a resume request, repair an empty file, or skip a torn tail.
    files = list(directory.glob(f'*_{session}.jsonl'))
    if len(files) != 1 or files[0].is_symlink() or not files[0].is_file():
        raise ValueError('missing or ambiguous session')
    # Only accept pi's v3 append-only tree. A user entry may already be
    # durable even if disposal interrupted the first assistant response.
    has_user = {None: False}
    leaf = None
    with files[0].open() as stream:
        header = json.loads(stream.readline())
        if not header_matches(header, session) or header.get('version') != 3:
            raise ValueError('session mismatch')
        for line in stream:
            entry = json.loads(line)
            if not line.endswith('\n') or not isinstance(entry, dict) or entry.get('type') == 'session':
                raise ValueError('invalid entry')
            leaf, parent = entry['id'], entry['parentId']
            if not isinstance(leaf, str) or not leaf or leaf in has_user or parent not in has_user:
                raise ValueError('invalid session tree')
            user = entry['type'] == 'message' and entry['message']['role'] == 'user'
            has_user[leaf] = has_user[parent] or user
    if not has_user[leaf]:
        raise ValueError('no conversation on active branch')
    return files[0]


def exit_code(code):
    return code if code >= 0 else 128 - code


def run_pi(ids, mode, model):
    directory = STORE / 'pi'
    session = ids['session_id']
    args = ['pi', '-p', '--mode', 'json', '--session-dir', str(directory), '--model', model]
    if directory.is_symlink():
        raise ValueError('invalid directory')
    if mode == 'resume':
        args += ['--session', str(native_file(directory, session))]
    elif mode in ('new', 'init-empty'):
        directory.mkdir(mode=0o700, exist_ok=mode == 'init-empty')
        if any(directory.iterdir()):
            raise ValueError('refusing to initialize over existing data')
        args += ['--session-id', session]
    else:
        raise ValueError('invalid mode')

    seen_header = False
    assistant_ok = False
    with (STATE / 'prompt').open('rb') as prompt, subprocess.Popen(
            args, cwd=WORK, stdin=prompt, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        for raw in proc.stdout:
            try:
                event = json.loads(raw)
            except (ValueError, RecursionError):
                continue
            if not isinstance(event, dict):
                continue
            if event.get('type') == 'session':
                if seen_header or not header_matches(event, session):
                    proc.terminate()
                    return exit_code(proc.wait()), False
                seen_header = True
            elif seen_header:
                success = observe(ids, event)
                if success is not None:
                    assistant_ok = success
        code = exit_code(proc.wait())
    if code or not seen_header:
        return code, False
    try:
        native_file(directory, session)
    except (OSError, ValueError, KeyError, TypeError, RecursionError):
        return code, False
    # JSON mode can exit 0 even when the model returned an error.
    return code, assistant_ok


def attempt(ids, mode, repo, commit, model):
    start = time.monotonic()
    emit(ids, 'attempt_start')
    code, success = 65, False
    try:
        for command in (['git', 'clone', '--no-checkout', f'https://github.com/{repo}.git', str(WORK)],
                        ['git', '-C', str(WORK), 'checkout', '--detach', commit]):
            result = subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if result.returncode:
                code = exit_code(result.returncode)
                break
        else:
            code, success = run_pi(ids, mode, model)
    except (OSError, ValueError, KeyError, TypeError, RecursionError):
        pass  # Exceptions may contain native session data or credentials.
    emit(ids, 'attempt_end', duration_ms=int(1000 * (time.monotonic() - start)),
         success=success, exit_code=code)
    return code


def main(args):
    os.umask(0o077)
    if args in (['submit'], ['wait']):
        # MCP uploads input first. Atomically publish once; never log the prompt.
        if args == ['submit']:
            os.link(STATE / 'input', STATE / 'prompt')
        while not (STATE / 'exit').exists():
            time.sleep(0.25)
        return int((STATE / 'exit').read_text())

    if len(args) != 4 or args[0] not in ('new', 'resume', 'init-empty') or not STORE.is_mount():
        return 64
    ids = identity()
    STATE.mkdir(mode=0o700)
    while not (STATE / 'prompt').exists():
        time.sleep(0.25)
    code = attempt(ids, *args)
    (STATE / 'pending').write_text(str(code))
    (STATE / 'pending').rename(STATE / 'exit')
    signal.pause()  # keep execd available for inspection until disposal/expiry
    return code


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception:
        sys.exit(70)  # Never send a traceback to container logs.
