"""Check the rendered gateway policy with PyYAML and dummy Helm values."""
import re
import subprocess
from pathlib import Path

import yaml

chart = Path(__file__).resolve().parents[1] / 'resources'
manifest = subprocess.check_output([
    'helm', 'template', 'test', str(chart), '--set-string',
    'appID=1,installID=1,privateKey=test,tls.certificate=test,tls.key=test',
])
objects = {doc['kind']: doc for doc in yaml.safe_load_all(manifest) if doc}
config = yaml.safe_load(objects['ConfigMap']['data']['envoy.yaml'])['static_resources']
listeners = {item['name']: item['filter_chains'][0]['filters'][0]['typed_config']
             for item in config['listeners']}
clusters = {item['name']: item for item in config['clusters']}
packages = set('cache.nixos.org channels.nixos.org codeload.github.com registry.npmjs.org '
               'proxy.golang.org sum.golang.org storage.googleapis.com pypi.org files.pythonhosted.org'.split())
connect = {domain: v['routes'][0]['route']['cluster']
           for v in listeners['proxy']['route_config']['virtual_hosts'] for domain in v['domains']}
assert set(connect) == {h + ':443' for h in packages | {'github.com', 'api.github.com'}}
assert all(connect[h + ':443'] == 'local-packages' for h in packages)
assert connect['github.com:443'] == connect['api.github.com:443'] == 'local-tls'
assert 'rds' in listeners['https']
# Scoped npm packages use e.g. /@types%2fnode, unlike the GitHub API.
assert listeners['packages']['path_with_escaped_slashes_action'] == 'KEEP_UNCHANGED'
assert listeners['https']['path_with_escaped_slashes_action'] == 'REJECT_REQUEST'
virtual_hosts = listeners['packages']['route_config']['virtual_hosts']
assert {v['name'] for v in virtual_hosts} == packages
for v in virtual_hosts:
    host = v['name']
    assert set(v['domains']) == {host, host + ':443'}
    assert {'authorization', 'proxy-authorization', 'cookie'} <= set(v['request_headers_to_remove'])
    route, = v['routes']
    assert route['route']['cluster'] == route['route']['host_rewrite_literal'] == host
    header, = route['match']['headers']
    assert header == {'name': ':method', 'string_match': {'safe_regex': {'regex': 'GET|HEAD'}}}
    if host == 'storage.googleapis.com':
        assert route['match']['prefix'] == '/proxy-golang-org-prod/'
    tls = clusters[host]['transport_socket']['typed_config']
    assert tls['sni'] == host and tls['auto_sni_san_validation']
    assert tls['common_tls_context']['validation_context']['trusted_ca']
print('Package policy OK:', len(packages), 'hosts')

# ESO interpolations are scalar values here; never fetch an installation token.
routes = yaml.safe_load(re.sub(r'{{.*?}}', 'fixture', (chart / 'routes.yaml').read_text()))
git, api = routes['resources'][0]['virtual_hosts']
archive, smart = git['routes']
assert 'request_headers_to_add' not in git and 'request_headers_to_add' not in archive
assert 'authorization' in archive['request_headers_to_remove']
pattern = archive['match']['safe_regex']['regex']
assert re.fullmatch(pattern, '/NixOS/nixpkgs/archive/abc123.tar.gz')
assert not re.fullmatch(pattern, '/NixOS/nixpkgs/git-receive-pack')
assert smart['request_headers_to_add'] and api['request_headers_to_add']
assert archive['match']['headers'][0]['string_match']['safe_regex']['regex'] == 'GET|HEAD'
print('Required SANs:', ','.join('DNS:' + domain.removesuffix(':443') for domain in sorted(connect)))
