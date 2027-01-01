import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import register from '../images/pi/extensions/new-api.js';

const keyNames = ['NEW_API_GPT_KEY', 'NEW_API_OPENROUTER_KEY', 'NEW_API_OPENCODE_GO_KEY'];

function setKeys(t, values) {
  for (const name of keyNames) {
    if (values[name] === undefined) delete process.env[name];
    else process.env[name] = values[name];
    t.after(() => delete process.env[name]);
  }
}

test('register GPT, OpenRouter, and OpenCode Go with independent keys and catalogs', async t => {
  setKeys(t, {
    NEW_API_GPT_KEY: 'dummy-gpt',
    NEW_API_OPENROUTER_KEY: 'dummy-openrouter',
    NEW_API_OPENCODE_GO_KEY: 'dummy-opencode-go',
  });
  const catalogs = {
    'Bearer dummy-gpt': [{ id: 'gpt-model', supported_endpoint_types: ['openai-response'] }],
    'Bearer dummy-openrouter': [{ id: 'openrouter-model' }],
    'Bearer dummy-opencode-go': [
      { id: 'opencode-go-model', supported_endpoint_types: ['openai'] },
      { id: 'unsupported-model', supported_endpoint_types: ['anthropic'] },
    ],
  };
  const requests = [];
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, 'http://new-api-console.new-api.svc/v1/models');
    assert.equal(options.redirect, 'error');
    requests.push(options.headers.Authorization);
    return Response.json({ data: catalogs[options.headers.Authorization] });
  });
  const providers = new Map();
  await register({ registerProvider(name, config) { providers.set(name, config); } });

  assert.deepEqual([...providers.keys()], ['new-api-gpt', 'new-api-openrouter', 'new-api-opencode-go']);
  assert.equal(providers.get('new-api-gpt').apiKey, '$NEW_API_GPT_KEY');
  assert.equal(providers.get('new-api-openrouter').apiKey, '$NEW_API_OPENROUTER_KEY');
  assert.equal(providers.get('new-api-opencode-go').apiKey, '$NEW_API_OPENCODE_GO_KEY');
  assert.equal(providers.get('new-api-gpt').baseUrl, 'http://new-api-console.new-api.svc/v1');
  assert.deepEqual(providers.get('new-api-gpt').models.map(m => [m.id, m.api]),
    [['gpt-model', 'openai-responses']]);
  assert.deepEqual(providers.get('new-api-openrouter').models.map(m => [m.id, m.api]),
    [['openrouter-model', 'openai-completions']]);
  assert.deepEqual(providers.get('new-api-opencode-go').models.map(m => [m.id, m.api]),
    [['opencode-go-model', 'openai-completions']]);
  const expectedRequests = ['Bearer dummy-gpt', 'Bearer dummy-openrouter', 'Bearer dummy-opencode-go'];
  assert.deepEqual(requests, expectedRequests);

  catalogs['Bearer dummy-gpt'] = [{ id: 'next-gpt' }];
  catalogs['Bearer dummy-openrouter'] = [{ id: 'next-openrouter' }];
  catalogs['Bearer dummy-opencode-go'] = [{ id: 'next-opencode-go' }];
  const refreshedGpt = await providers.get('new-api-gpt').refreshModels({ signal: new AbortController().signal });
  const refreshedOpenrouter = await providers.get('new-api-openrouter').refreshModels();
  const refreshedOpencodeGo = await providers.get('new-api-opencode-go').refreshModels();
  assert.deepEqual(refreshedGpt.map(m => m.id), ['next-gpt']);
  assert.deepEqual(refreshedOpenrouter.map(m => m.id), ['next-openrouter']);
  assert.deepEqual(refreshedOpencodeGo.map(m => m.id), ['next-opencode-go']);
  assert.deepEqual(requests.slice(3), expectedRequests);
});

test('missing keys skip only their providers and make no requests without keys', async t => {
  setKeys(t, { NEW_API_OPENROUTER_KEY: 'dummy-openrouter' });
  const fetch = t.mock.method(globalThis, 'fetch', async () => Response.json({ data: [] }));
  const names = [];
  await register({ registerProvider(name) { names.push(name); } });
  assert.deepEqual(names, ['new-api-openrouter']);
  assert.equal(fetch.mock.callCount(), 1);

  delete process.env.NEW_API_OPENROUTER_KEY;
  await register({});
  assert.equal(fetch.mock.callCount(), 1);
});

const routes = [
  ['new-api-gpt', 'GPT', 'dummy-gpt'],
  ['new-api-openrouter', 'OpenRouter', 'dummy-openrouter'],
  ['new-api-opencode-go', 'OpenCode Go', 'dummy-opencode-go'],
];

for (const [failedId, failedName, failedKey] of routes) {
  test(`${failedId} discovery failure does not block other providers`, async t => {
    setKeys(t, Object.fromEntries(keyNames.map((key, index) => [key, routes[index][2]])));
    const warning = t.mock.method(console, 'warn', () => {});
    const requests = [];
    t.mock.method(globalThis, 'fetch', async (_url, { headers }) => {
      requests.push(headers.Authorization);
      return headers.Authorization === `Bearer ${failedKey}`
        ? new Response('response body must not be logged', { status: 401 })
        : Response.json({ data: [{ id: 'available-model' }] });
    });
    const names = [];
    await register({ registerProvider(name) { names.push(name); } });
    assert.deepEqual(names, routes.map(([id]) => id).filter(id => id !== failedId));
    assert.deepEqual(requests, routes.map(([, , key]) => `Bearer ${key}`));
    assert.deepEqual(warning.mock.calls.map(call => call.arguments),
      [[`New API (${failedName}): model discovery failed`]]);
  });
}

// Offline checks read only these templates, never environment values or secrets.
function template(path) {
  return readFileSync(new URL(path, import.meta.url), 'utf8');
}

test('Helmfile maps each New API key to the resources chart', () => {
  const helmfile = template('../helmfile.yaml.gotmpl');
  const release = helmfile.split('  - name: opensandbox-resources\n')[1]?.split('\n  - name: ')[0];
  assert.ok(release?.includes('chart: ./resources'));
  for (const [suffix, value] of [
    ['gpt', 'sandboxPiGptApiKey'],
    ['openrouter', 'sandboxPiOpenrouterApiKey'],
    ['opencode-go', 'sandboxPiOpencodeGoApiKey'],
  ]) {
    const key = `newApi.sandbox-pi-${suffix}-api-key`;
    assert.ok(release.includes(`${value}: {{ required "${key} is required" (.Values | get "${key}" "") | quote }}`),
      `missing Helmfile mapping for ${value}`);
  }
});

test('Pi chart maps each value into the sandbox-pi Secret', () => {
  const [secret] = template('../resources/templates/pi.yaml').split('\n---\n');
  assert.ok(secret.includes('kind: Secret\nmetadata:\n  name: sandbox-pi\n  namespace: opensandbox'));
  for (const [key, value] of [
    ['gpt-api-key', 'sandboxPiGptApiKey'],
    ['openrouter-api-key', 'sandboxPiOpenrouterApiKey'],
    ['opencode-go-api-key', 'sandboxPiOpencodeGoApiKey'],
  ]) {
    assert.ok(secret.includes(`${key}: {{ required "Missing ${value}" .Values.${value} | b64enc | quote }}`),
      `missing Secret mapping for ${key}`);
  }
});

test('admission injects one Secret ref per route only for Pi and strips all incoming duplicates', () => {
  const [, policy] = template('../resources/templates/pi.yaml').split('\n---\n');
  const patch = policy.split('patchType: JSONPatch')[1];
  assert.ok(policy.includes("object.spec.containers[0].name == 'sandbox' &&\n" +
    "        object.spec.containers[0].image in [variables.piImage, variables.piImage + ':latest']"));
  assert.ok(policy.includes("'opensandbox.io/new-api': variables.isPi ? 'pi' : 'disabled'"));
  assert.ok(patch?.includes("!variables.isPi ? [] : [JSONPatch{\n" +
    "            op: 'add', path: '/spec/containers/0/env',\n" +
    '            value: (has(object.spec.containers[0].env) ? object.spec.containers[0].env : [])'));
  const filter = keyNames.map(name => `e.name != '${name}'`).join(' && ');
  assert.ok(patch.includes(`.filter(e, ${filter}) + [`), 'must filter every incoming copy of each key');
  const refs = [...patch.matchAll(/name: '(NEW_API_[A-Z_]+)',\s+valueFrom: Object\.spec\.containers\.env\.valueFrom\{\s+secretKeyRef: Object\.spec\.containers\.env\.valueFrom\.secretKeyRef\{\s+name: 'sandbox-pi', key: '([^']+)'/g)];
  assert.deepEqual(refs.map(([, name, key]) => [name, key]), [
    ['NEW_API_GPT_KEY', 'gpt-api-key'],
    ['NEW_API_OPENROUTER_KEY', 'openrouter-api-key'],
    ['NEW_API_OPENCODE_GO_KEY', 'opencode-go-api-key'],
  ]);
});

test('authorization errors identify the provider without echoing response bodies', async t => {
  setKeys(t, { NEW_API_GPT_KEY: 'dummy-gpt' });
  t.mock.method(globalThis, 'fetch', async () => new Response('sensitive', { status: 401 }));
  await assert.rejects(register({}), { message: 'New API (GPT): HTTP 401' });
});
