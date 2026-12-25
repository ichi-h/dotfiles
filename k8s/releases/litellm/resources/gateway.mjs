import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { pipeline } from 'node:stream/promises';

const path = '/v1/chat/completions';
const fields = ['model', 'messages', 'stream', 'stream_options', 'store', 'max_tokens',
  'max_completion_tokens', 'temperature', 'tools', 'tool_choice'];
const only = (obj, keys) => obj && typeof obj === 'object' && !Array.isArray(obj)
  && Object.keys(obj).every(key => keys.includes(key));
const optional = (value, check) => value === undefined || check(value);
const text = value => typeof value === 'string';
const tokens = n => Number.isInteger(n) && n > 0 && n <= 32768;

// Text and client-side function calls only. In particular, no remote media or MCP tools.
function message(m) {
  return only(m, ['role', 'content', 'tool_calls', 'tool_call_id', 'name'])
    && ['system', 'developer', 'user', 'assistant', 'tool'].includes(m.role)
    && optional(m.name, text) && optional(m.tool_call_id, text)
    && (m.content == null || text(m.content) || (Array.isArray(m.content) && m.content.every(
      part => only(part, ['type', 'text']) && part.type === 'text' && text(part.text))))
    && optional(m.tool_calls, calls => Array.isArray(calls) && calls.every(call =>
      only(call, ['type', 'id', 'function']) && call.type === 'function' && text(call.id)
      && only(call.function, ['name', 'arguments']) && text(call.function.name)
      && text(call.function.arguments)));
}

function allowed(body) {
  return only(body, fields) && body.model === 'or-code'
    && Array.isArray(body.messages) && body.messages.length > 0 && body.messages.every(message)
    && optional(body.stream, x => typeof x === 'boolean')
    && optional(body.stream_options, x => only(x, ['include_usage']) && typeof x.include_usage === 'boolean')
    && optional(body.store, x => x === false) && optional(body.temperature, Number.isFinite)
    && optional(body.max_tokens, tokens) && optional(body.max_completion_tokens, tokens)
    && optional(body.tool_choice, x => ['auto', 'none', 'required'].includes(x))
    && optional(body.tools, tools => Array.isArray(tools) && tools.every(tool =>
      only(tool, ['type', 'function']) && tool.type === 'function'
      && only(tool.function, ['name', 'description', 'parameters', 'strict']) && text(tool.function.name)));
}

export function gateway(key, upstream = 'http://127.0.0.1:4000') {
  if (!key) throw new Error('missing internal key');
  const starts = [];
  let active = 0;
  return createServer({ requestTimeout: 30000 }, async (req, res) => {
    const fail = status => { res.writeHead(status); res.end(); };
    if (req.method !== 'POST' || req.url !== path) return fail(404);
    if (req.headers['content-type']?.split(';')[0] !== 'application/json') return fail(415);
    const now = Date.now();
    while (starts[0] <= now - 60000) starts.shift();
    if (active >= 4 || starts.length >= 60) return fail(429);
    starts.push(now);
    active++;
    const controller = new AbortController();
    res.on('close', () => controller.abort());
    try {
      const chunks = [];
      let size = 0;
      for await (const chunk of req.iterator({ destroyOnReturn: false })) {
        size += chunk.length;
        if (size > 8 * 1024 * 1024) return fail(413);
        chunks.push(chunk);
      }
      let body;
      try { body = JSON.parse(Buffer.concat(chunks)); } catch { return fail(400); }
      if (!allowed(body)) return fail(400);
      // Never forward caller headers, URL, or the original ambiguous JSON bytes.
      const reply = await fetch(upstream + path, {
        method: 'POST', redirect: 'error', body: JSON.stringify(body),
        headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json' },
        signal: AbortSignal.any([controller.signal, AbortSignal.timeout(300000)]),
      });
      if (!reply.ok) {
        await reply.body?.cancel();
        return fail(reply.status === 429 ? 429 : 502);
      }
      res.writeHead(200, { 'content-type': body.stream ? 'text/event-stream' : 'application/json' });
      await pipeline(reply.body, res);
    } catch {
      if (!res.headersSent && !res.destroyed) fail(502);
      else res.destroy();
    } finally {
      active--;
    }
  });
}

if (import.meta.main) gateway(readFileSync('/auth/master', 'utf8').trim()).listen(8080, '0.0.0.0');
