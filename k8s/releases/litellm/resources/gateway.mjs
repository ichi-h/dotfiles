import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { pipeline } from 'node:stream/promises';

const chatPath = '/v1/chat/completions';
const responsesPath = '/v1/responses';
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

function allowedChat(body) {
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

// Responses uses flat tool declarations and replays typed items instead of messages.
const listOf = (items, check) => Array.isArray(items) && items.every(check);
const inputText = part => only(part, ['type', 'text']) && part.type === 'input_text' && text(part.text);

function responseItem(item) {
  switch (item?.type) {
    case undefined:
      return only(item, ['role', 'content']) && ['developer', 'system', 'user'].includes(item.role)
        && (text(item.content) || listOf(item.content, inputText));
    case 'message':
      return only(item, ['type', 'id', 'role', 'status', 'phase', 'content']) && text(item.id)
        && item.role === 'assistant' && item.status === 'completed' && optional(item.phase, text)
        && listOf(item.content, part => only(part, ['type', 'text', 'annotations'])
          && part.type === 'output_text' && text(part.text)
          && optional(part.annotations, a => Array.isArray(a) && !a.length));
    case 'reasoning':
      return only(item, ['type', 'id', 'summary', 'encrypted_content', 'status']) && text(item.id)
        && optional(item.status, x => x === 'completed') && text(item.encrypted_content)
        && listOf(item.summary, part => only(part, ['type', 'text'])
          && part.type === 'summary_text' && text(part.text));
    case 'function_call':
      return only(item, ['type', 'id', 'call_id', 'name', 'arguments', 'status'])
        && optional(item.id, text) && text(item.call_id) && text(item.name)
        && text(item.arguments) && item.status === 'completed';
    case 'function_call_output':
      return only(item, ['type', 'call_id', 'output']) && text(item.call_id)
        && (text(item.output) || listOf(item.output, inputText));
    default:
      return false;
  }
}

function allowedResponses(body) {
  return only(body, ['model', 'stream', 'store', 'input', 'tools', 'tool_choice', 'reasoning', 'include'])
    && body.model === 'chatgpt-code' && body.stream === true && body.store === false
    && listOf(body.input, responseItem) && body.input.length > 0
    && optional(body.include, x => Array.isArray(x) && x.length === 1 && x[0] === 'reasoning.encrypted_content')
    && optional(body.reasoning, r => only(r, ['effort', 'summary'])
      && ['none', 'low', 'medium', 'high', 'xhigh'].includes(r.effort) && optional(r.summary, x => x === 'auto'))
    && optional(body.tool_choice, x => ['auto', 'none', 'required'].includes(x))
    && optional(body.tools, tools => listOf(tools, tool =>
      only(tool, ['type', 'name', 'description', 'parameters', 'strict']) && tool.type === 'function'
      && text(tool.name) && optional(tool.description, text) && (tool.strict == null || typeof tool.strict === 'boolean')
      && tool.parameters && typeof tool.parameters === 'object' && !Array.isArray(tool.parameters)));
}

export function gateway(key, upstream = 'http://127.0.0.1:4000', chatgpt = false) {
  if (!key) throw new Error('missing internal key');
  const routes = new Map([[chatPath, allowedChat]]);
  if (chatgpt) routes.set(responsesPath, allowedResponses);
  const starts = [];
  let active = 0;
  let responsesActive = false;
  return createServer({ requestTimeout: 30000 }, async (req, res) => {
    const fail = status => { res.writeHead(status); res.end(); };
    const allowed = routes.get(req.url);
    if (req.method !== 'POST' || !allowed) return fail(404);
    if (req.headers['content-type']?.split(';')[0] !== 'application/json') return fail(415);
    const now = Date.now();
    while (starts[0] <= now - 60000) starts.shift();
    // LiteLLM 1.115.0 threads can race when refreshing the shared OAuth file.
    const isResponses = req.url === responsesPath;
    if (active >= 4 || starts.length >= 60 || (isResponses && responsesActive)) return fail(429);
    if (isResponses) responsesActive = true;
    starts.push(now);
    active++;
    const controller = new AbortController();
    res.on('close', () => {
      // A disconnect must not release the slot while LiteLLM could still be refreshing.
      if (!isResponses || res.headersSent) controller.abort();
    });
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
      if (res.destroyed) return;
      if (!allowed(body)) return fail(400);
      // Never forward caller headers, URL, or the original ambiguous JSON bytes.
      const reply = await fetch(upstream + req.url, {
        method: 'POST', redirect: 'error', body: JSON.stringify(body),
        headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json' },
        signal: AbortSignal.any([controller.signal, AbortSignal.timeout(300000)]),
      });
      if (res.destroyed) return controller.abort();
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
      if (isResponses) responsesActive = false;
    }
  });
}

if (import.meta.main) {
  const key = readFileSync('/auth/master', 'utf8').trim();
  gateway(key, undefined, process.env.CHATGPT_ENABLED === 'true').listen(8080, '0.0.0.0');
}
