// Cluster-local DNS resolves to the New API instance in this environment.
const baseUrl = 'http://new-api-console.new-api.svc/v1';

async function discover({ signal } = {}) {
  const timeout = AbortSignal.timeout(5000);
  const response = await fetch(`${baseUrl}/models`, {
    headers: { Authorization: `Bearer ${process.env.NEW_API_KEY}` },
    redirect: 'error',
    signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
  });
  if (!response.ok) throw new Error(`New API: HTTP ${response.status}`);
  const { data } = await response.json();
  if (!Array.isArray(data)) throw new Error('New API: invalid model catalog');

  const models = [];
  for (const { id, supported_endpoint_types: endpoints } of data) {
    if (typeof id !== 'string' || !id.trim()) continue;
    // Older OpenAI-compatible catalogs omit endpoint metadata.
    const responses = endpoints?.includes('openai-response');
    if (!responses && endpoints?.length && !endpoints.includes('openai')) continue;
    models.push({
      id, name: id, type: 'chat',
      api: responses ? 'openai-responses' : 'openai-completions',
      // /models does not advertise limits or prices. Billing stays in New API.
      input: ['text'], reasoning: false, contextWindow: 32768, maxTokens: 8192,
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
    });
  }
  return models;
}

export default async function register(pi) {
  if (!process.env.NEW_API_KEY) return;
  pi.registerProvider('new-api', {
    name: 'New API', baseUrl, apiKey: '$NEW_API_KEY',
    // Print/RPC sessions need models before the interactive refresh runs.
    models: await discover(),
    refreshModels: discover,
  });
}
