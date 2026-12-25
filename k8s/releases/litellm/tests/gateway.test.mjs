import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';
import { gateway } from '../resources/gateway.mjs';

const path = '/v1/chat/completions';
const chat = { model: 'or-code', messages: [{ role: 'user', content: 'ping' }], stream: true };

async function listen(t, server) {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => { server.close(); server.closeAllConnections(); });
  return `http://127.0.0.1:${server.address().port}`;
}

test('only forwards inference; replaces credentials and streams before completion', async t => {
  const calls = [];
  let finish;
  const upstream = await listen(t, createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    calls.push({ headers: req.headers, url: req.url, body: JSON.parse(body) });
    res.writeHead(200, { 'content-type': 'text/event-stream', 'x-internal': 'private' });
    res.write('data: first\n\n');
    finish = () => res.end('data: [DONE]\n\n');
  }));
  const url = await listen(t, gateway('test-only', upstream));
  const send = (body, route = path) => fetch(url + route, {
    method: 'POST', body: JSON.stringify(body), signal: AbortSignal.timeout(3000),
    headers: { 'content-type': 'application/json', authorization: 'Bearer client', 'x-api-key': 'client' },
  });
  for (const route of ['/key/generate', '/v1/models', path + '?api_base=x']) {
    assert.equal((await send(chat, route)).status, 404);
  }
  for (const override of [
    { model: 'other' }, { api_base: 'x' }, { extra_body: {} }, { api_key: 'x' },
    { tools: [{ type: 'mcp', server_url: 'x' }] }, { stream_options: { api_base: 'x' } },
    { messages: [{ role: 'user', content: [{ type: 'image_url', image_url: { url: 'x' } }] }] },
  ]) assert.equal((await send({ ...chat, ...override })).status, 400);
  assert.equal(calls.length, 0);
  const body = { ...chat, tools: [{ type: 'function', function: { name: 'read', parameters: {} } }] };
  const result = await send(body);
  assert.equal(result.status, 200);
  assert.equal(result.headers.get('x-internal'), null);
  const reader = result.body.getReader();
  const read = async () => new TextDecoder().decode((await reader.read()).value);
  assert.equal(await read(), 'data: first\n\n');
  finish();
  assert.equal(await read(), 'data: [DONE]\n\n');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].headers.authorization, 'Bearer test-only');
  assert.equal(calls[0].headers['x-api-key'], undefined);
  assert.equal(calls[0].url, path);
  assert.deepEqual(calls[0].body, body);
});

test('limits concurrent calls and masks upstream errors', async t => {
  const pending = [];
  const ready = Promise.withResolvers();
  const upstream = await listen(t, createServer((req, res) => {
    req.resume();
    pending.push(res);
    if (pending.length === 4) ready.resolve();
  }));
  const url = await listen(t, gateway('test-only', upstream));
  const send = () => fetch(url + path, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify(chat), signal: AbortSignal.timeout(5000),
  });
  const calls = Array.from({ length: 4 }, send);
  await ready.promise;
  const rejected = await send();
  assert.equal(rejected.status, 429);
  for (const res of pending) res.writeHead(500).end('sensitive upstream error');
  for (const response of await Promise.all(calls)) {
    assert.equal(response.status, 502);
    assert.equal(await response.text(), '');
  }
});
