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


text = '  プロンプト\n\r\t😀 '
prompt = dict(event, event_type='prompt_text', text=text, chunk_index=0, chunk_end=True)
answer = dict(event, event_type='answer_text', text='😀'*1024, chunk_index=3, chunk_end=False)
usage_cases = [
    ({'usage_known': True, 'input_tokens': 123, 'output_tokens': 45,
      'cache_read_tokens': 0, 'cache_write_tokens': 0},
     {'usage_known': True, 'input_tokens': 123, 'output_tokens': 45,
      'cache_read_tokens': 0, 'cache_write_tokens': 0}),
    ({'usage_known': True, 'input_tokens': 0, 'output_tokens': 1.5, 'cache_write_tokens': 7},
     {'usage_known': True, 'input_tokens': 0, 'cache_write_tokens': 7}),
    ({'usage_known': False, 'input_tokens': 0, 'output_tokens': 45}, {'usage_known': False}),
    ({'usage_known': 'SECRET', 'output_tokens': 45}, {}),
    ({'usage_known': 1}, {}),
    ({'usage_known': True}, {'usage_known': False}),
    ({'usage_known': True, 'input_tokens': 'SECRET', 'output_tokens': -1,
      'cache_read_tokens': True, 'cache_write_tokens': 9007199254740992}, {'usage_known': False}),
    ({'usage_known': True, 'input_tokens': 0, 'output_tokens': 0,
      'cache_read_tokens': 0, 'cache_write_tokens': 0}, {'usage_known': False}),
    ({'usage_known': True, 'output_tokens': 0, 'cache_read_tokens': 1.5}, {'usage_known': False}),
]
answer_cases = [
    ({'answer_captured': True, 'answer_chunk_count': 7}, {'answer_captured': True, 'answer_chunk_count': 7}),
    ({'answer_captured': False, 'answer_chunk_count': 0}, {'answer_captured': False, 'answer_chunk_count': 0}),
    ({'answer_captured': False, 'answer_chunk_count': 2}, {'answer_captured': False, 'answer_chunk_count': 2}),
    ({'answer_captured': 'SECRET', 'answer_chunk_count': 'SECRET'}, {}),
    ({'answer_captured': 1, 'answer_chunk_count': True}, {}),
    ({'answer_chunk_count': 1.5}, {}),
    ({'answer_chunk_count': -1}, {}),
    ({'answer_chunk_count': 9007199254740992}, {}),
]
rows = [
    {'kubernetes': meta, 'extra': 'SECRET',
     'message': frame(dict(event, text='SECRET', usage_known=True, input_tokens=7,
                           answer_captured=True, answer_chunk_count=1))},
    {'kubernetes': meta, 'message': frame(prompt)},
    {'file': path, 'message': frame(answer)},
    *[{'file': path, 'message': frame(dict(prompt, **change))} for change in (
        {'text': 42}, {'text': 'x' * 4097}, {'chunk_index': -1}, {'chunk_index': 0.5},
        {'chunk_index': '0'}, {'chunk_end': 'true'},
    )],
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
    *[{'file': path, 'message': frame(dict(event, event_type='message_end', **fields))}
      for fields, _ in usage_cases],
    *[{'file': path, 'message': frame(dict(event, event_type='attempt_end', **fields))}
      for fields, _ in answer_cases],
]
with tempfile.TemporaryDirectory() as tmp:
    config['data_dir'] = tmp
    file = Path(tmp) / 'vector.json'
    file.write_text(json.dumps(config))
    result = subprocess.run(['vector', '--config', str(file)], timeout=15,
                            input=''.join(json.dumps(r) + '\n' for r in rows), text=True, capture_output=True)
    assert result.returncode == 0, result.stderr
    assert 'SECRET' not in result.stdout + result.stderr
    clean, prompt_out, answer_out, fallback, deleted, normal, unrelated, other, *metrics_out = map(
        json.loads, result.stdout.splitlines())
    for raw, out in [(prompt, prompt_out), (answer, answer_out)]:
        assert all(out[k] == raw[k] for k in (*ids, 'event_type', 'text', 'chunk_index', 'chunk_end'))
        assert not {'message', 'tool_name', 'success', 'duration_ms', 'args'} & out.keys()
    assert ids.items() <= clean.items() and clean['success'] and clean['duration_ms'] == 10
    assert clean['tool_name'] == 'read' and 'message' not in clean
    assert ids.items() <= fallback.items()
    assert not {'tool_name', 'success', 'message', 'duration_ms', 'input_tokens', 'exit_code'} & fallback.keys()
    assert deleted['message'] == 'unmarked after deletion'
    assert normal['message'] == 'normal sandbox'
    assert other['message'] == 'different namespace'
    assert unrelated['message'] == 'unrelated'
    assert len(metrics_out) == len(usage_cases) + len(answer_cases)
    usage_out = metrics_out[:len(usage_cases)]
    for out, (_, expected) in zip(usage_out, usage_cases):
        assert out['event_type'] == 'message_end'
        actual = {k: v for k, v in out.items() if k == 'usage_known' or k.endswith('_tokens')}
        assert actual == expected, (actual, expected)
        if 'usage_known' in expected:
            assert actual['usage_known'] is expected['usage_known']
    answer_fields = {'answer_captured', 'answer_chunk_count'}
    for out, (_, expected) in zip(metrics_out[len(usage_cases):], answer_cases):
        assert out['event_type'] == 'attempt_end'
        actual = {k: out[k] for k in answer_fields & out.keys()}
        assert actual == expected, (actual, expected)
        for k in expected:
            assert type(actual[k]) is type(expected[k])
    assert not ({'usage_known', 'input_tokens'} | answer_fields) & clean.keys()
print('PASS: typed usage and answer fields, session allowlist, malformed records, canary, fallback, Loki labels')
