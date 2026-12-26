import assert from 'node:assert/strict';
import test from 'node:test';
import register from '../images/pi/extensions/new-api.js';

test('discover with the virtual key and replace the catalog on refresh', async t => {
  process.env.NEW_API_KEY = 'dummy-key';
  let data = [{ id: 'first', supported_endpoint_types: ['openai-response'] },
    { id: 'image', supported_endpoint_types: ['image-generation'] }];
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, 'http://new-api-console.new-api.svc/v1/models');
    assert.equal(options.headers.Authorization, 'Bearer dummy-key');
    assert.equal(options.redirect, 'error');
    return Response.json({ data });
  });
  let provider;
  await register({ registerProvider(name, config) {
    assert.equal(name, 'new-api');
    provider = config;
  }});
  assert.equal(provider.apiKey, '$NEW_API_KEY');
  assert.equal(provider.baseUrl, 'http://new-api-console.new-api.svc/v1');
  assert.deepEqual(provider.models.map(m => [m.id, m.api]), [['first', 'openai-responses']]);
  data = [{ id: 'second' }];
  const refreshed = await provider.refreshModels({ signal: new AbortController().signal });
  assert.deepEqual(refreshed.map(m => [m.id, m.api]), [['second', 'openai-completions']]);
});

test('missing key makes no request; authorization errors never echo response bodies', async t => {
  const fetch = t.mock.method(globalThis, 'fetch', async () => new Response('sensitive', { status: 401 }));
  delete process.env.NEW_API_KEY;
  await register({});
  assert.equal(fetch.mock.callCount(), 0);
  process.env.NEW_API_KEY = 'dummy-key';
  await assert.rejects(register({}), { message: 'New API: HTTP 401' });
});
