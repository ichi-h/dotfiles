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
path = '/var/log/pods/opensandbox_pi-attempt-abc-0_uid/sandbox/0.log'
rows = [
    {'file': path, 'message': json.dumps(event), 'extra': 'SECRET'},
    {'file': path, 'message': 'SECRET malformed'},
    {'file': path, 'message': json.dumps(dict(event, event_type='SECRET'))},
    {'file': path, 'message': json.dumps(dict(event, session_id='SECRET'))},
    {'file': '/var/log/containers/pi-attempt-abc-0_opensandbox_sandbox-x.log', 'message': 'SECRET'},
    {'kubernetes': {'pod_name': 'pi-attempt-x', 'pod_namespace': 'opensandbox'}, 'message': 'SECRET'},
    {'file': '/var/log/pods/default_app_uid/main/0.log', 'message': 'unrelated'},
]
with tempfile.TemporaryDirectory() as tmp:
    config['data_dir'] = tmp
    file = Path(tmp) / 'vector.json'
    file.write_text(json.dumps(config))
    result = subprocess.run(['vector', '--config', str(file)], timeout=15, check=True,
                            input=''.join(json.dumps(r) + '\n' for r in rows), text=True, capture_output=True)
    assert 'SECRET' not in result.stdout + result.stderr
    clean, unrelated = map(json.loads, result.stdout.splitlines())
    assert ids.items() <= clean.items() and clean['success'] and clean['duration_ms'] == 10
    assert clean['tool_name'] == 'read' and 'message' not in clean
    assert unrelated['message'] == 'unrelated'
print('PASS: session allowlist, bad records, metadata fallback, unrelated logs, Loki labels')
