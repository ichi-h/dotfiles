import assert from 'node:assert/strict';
import test from 'node:test';
import register from '../images/pi/extensions/new-api.js';

const keyNames = ['NEW_API_GPT_KEY', 'NEW_API_OPENROUTER_KEY'];

function setKeys(t, values) {
  for (const name of keyNames) {
    if (values[name] === undefined) delete process.env[name];
    else process.env[name] = values[name];
    t.after(() => delete process.env[name]);
  }
}

test('register GPT and OpenRouter providers with independent keys and catalogs', async t => {
  setKeys(t, { NEW_API_GPT_KEY: 'dummy-gpt', NEW_API_OPENROUTER_KEY: 'dummy-openrouter' });
  const catalogs = {
    'Bearer dummy-gpt': [{ id: 'gpt-model', supported_endpoint_types: ['openai-response'] }],
    'Bearer dummy-openrouter': [{ id: 'openrouter-model' }],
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

  assert.deepEqual([...providers.keys()], ['new-api-gpt', 'new-api-openrouter']);
  assert.equal(providers.get('new-api-gpt').apiKey, '$NEW_API_GPT_KEY');
  assert.equal(providers.get('new-api-openrouter').apiKey, '$NEW_API_OPENROUTER_KEY');
  assert.equal(providers.get('new-api-gpt').baseUrl, 'http://new-api-console.new-api.svc/v1');
  assert.deepEqual(providers.get('new-api-gpt').models.map(m => [m.id, m.api]),
    [['gpt-model', 'openai-responses']]);
  assert.deepEqual(providers.get('new-api-openrouter').models.map(m => [m.id, m.api]),
    [['openrouter-model', 'openai-completions']]);
  assert.deepEqual(requests, ['Bearer dummy-gpt', 'Bearer dummy-openrouter']);

  catalogs['Bearer dummy-gpt'] = [{ id: 'next-gpt' }];
  catalogs['Bearer dummy-openrouter'] = [{ id: 'next-openrouter' }];
  const refreshedGpt = await providers.get('new-api-gpt').refreshModels({ signal: new AbortController().signal });
  const refreshedOpenrouter = await providers.get('new-api-openrouter').refreshModels();
  assert.deepEqual(refreshedGpt.map(m => m.id), ['next-gpt']);
  assert.deepEqual(refreshedOpenrouter.map(m => m.id), ['next-openrouter']);
  assert.deepEqual(requests.slice(2), ['Bearer dummy-gpt', 'Bearer dummy-openrouter']);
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

test('authorization errors identify the provider without echoing response bodies', async t => {
  setKeys(t, { NEW_API_GPT_KEY: 'dummy-gpt' });
  t.mock.method(globalThis, 'fetch', async () => new Response('sensitive', { status: 401 }));
  await assert.rejects(register({}), { message: 'New API (GPT): HTTP 401' });
});
