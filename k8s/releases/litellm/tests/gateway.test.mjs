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

const responses = '/v1/responses';
const codex = {
  model: 'chatgpt-code', stream: true, store: false,
  reasoning: { effort: 'medium', summary: 'auto' }, include: ['reasoning.encrypted_content'],
  tools: [{ type: 'function', name: 'read', description: 'Read', parameters: { type: 'object' }, strict: null }],
  input: [
    { role: 'developer', content: 'Use read' },
    { role: 'user', content: [{ type: 'input_text', text: 'Read the file' }] },
    { type: 'message', id: 'msg_1', role: 'assistant', status: 'completed',
      content: [{ type: 'output_text', text: 'Checking', annotations: [] }] },
    { type: 'reasoning', id: 'rs_1', summary: [{ type: 'summary_text', text: 'Checking' }], encrypted_content: 'fixture' },
    { type: 'function_call', id: 'fc_1', call_id: 'call_1', name: 'read', arguments: '{}', status: 'completed' },
    { type: 'function_call_output', call_id: 'call_1', output: 'result' },
  ],
};

test('Responses is opt-in, stateless and limited to pi text and function calls', async t => {
  const calls = [];
  const upstream = await listen(t, createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    calls.push({ url: req.url, headers: req.headers, body: JSON.parse(body) });
    res.end('data: done\n\n');
  }));
  const send = (url, body, route = responses) => fetch(url + route, {
    method: 'POST', body: JSON.stringify(body), signal: AbortSignal.timeout(3000),
    headers: { 'content-type': 'application/json', authorization: 'Bearer client', 'chatgpt-account-id': 'client' },
  });
  const disabled = await listen(t, gateway('test-only', upstream));
  assert.equal((await send(disabled, codex)).status, 404);
  const url = await listen(t, gateway('test-only', upstream, true));
  assert.equal((await send(url, codex, responses + '?debug=true')).status, 404);
  assert.equal((await send(url, { ...chat, model: codex.model }, path)).status, 400);
  for (const override of [
    { model: 'or-code' }, { api_base: 'x' }, { chatgpt_auth_file: 'x' }, { api_key: 'x' },
    { store: true }, { stream: false }, { previous_response_id: 'x' }, { background: true },
    { tools: [{ type: 'mcp', server_url: 'x' }] }, { tools: [{ type: 'web_search' }] },
    { include: ['web_search_call.action.sources'] }, { reasoning: { effort: 'low', extra_body: {} } },
    { input: [{ type: 'item_reference', id: 'x' }] },
    { input: [{ role: 'user', content: [{ type: 'input_image', image_url: 'x' }] }] },
    { input: [{ type: 'function_call_output', call_id: 'x', output: [{ type: 'input_file', file_url: 'x' }] }] },
  ]) assert.equal((await send(url, { ...codex, ...override })).status, 400, JSON.stringify(override));
  assert.equal(calls.length, 0);
  const reply = await send(url, codex);
  assert.equal(reply.status, 200);
  assert.equal(reply.headers.get('content-type'), 'text/event-stream');
  assert.equal(await reply.text(), 'data: done\n\n');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, responses);
  assert.equal(calls[0].headers.authorization, 'Bearer test-only');
  assert.equal(calls[0].headers['chatgpt-account-id'], undefined);
  assert.deepEqual(calls[0].body, codex);
});

test('serializes ChatGPT requests without blocking or-code', async t => {
  const ready = Promise.withResolvers();
  let count = 0;
  const upstream = await listen(t, createServer((req, res) => {
    req.resume();
    if (req.url === responses && ++count === 1) return ready.resolve(res);
    res.end('data: done\n\n');
  }));
  const url = await listen(t, gateway('test-only', upstream, true));
  const send = (route = responses, body = codex) => fetch(url + route, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body), signal: AbortSignal.timeout(3000),
  });
  const first = send();
  const pending = await ready.promise;
  try {
    assert.equal((await send()).status, 429);
    assert.equal((await send(path, chat)).status, 200);
    pending.write('data: first\n\n');
    assert.equal((await first).status, 200);
    assert.equal((await send()).status, 429);
    assert.equal(count, 1);
  } finally {
    pending.end('data: done\n\n');
    await (await first).text();
  }
  assert.equal((await send()).status, 200);
});

test('keeps ChatGPT auth in flight on early disconnect and releases the slot on failure', async t => {
  const ready = Promise.withResolvers();
  let count = 0;
  const upstream = await listen(t, createServer((req, res) => {
    req.resume();
    if (++count === 1) return ready.resolve(res);
    if (count === 2) return res.destroy();
    res.end('data: done\n\n');
  }));
  const server = gateway('test-only', upstream, true);
  const disconnected = Promise.withResolvers();
  server.once('request', (req, res) => res.once('close', disconnected.resolve));
  const url = await listen(t, server);
  const send = (signal = AbortSignal.timeout(3000)) => fetch(url + responses, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify(codex), signal,
  });
  const client = new AbortController();
  const first = send(client.signal);
  const pending = await ready.promise;
  client.abort();
  await assert.rejects(first, { name: 'AbortError' });
  await disconnected.promise;
  assert.equal((await send()).status, 429);
  assert.equal(pending.destroyed, false);
  const closed = once(pending, 'close', { signal: AbortSignal.timeout(3000) });
  pending.flushHeaders();
  await closed;
  assert.equal((await send()).status, 502);
  assert.equal((await send()).status, 200);
});
