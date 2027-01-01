// Cluster-local DNS resolves to the New API instance in this environment.
const baseUrl = 'http://new-api-console.new-api.svc/v1';

const providers = [
  { id: 'new-api-gpt', name: 'New API (GPT)', keyName: 'NEW_API_GPT_KEY' },
  { id: 'new-api-openrouter', name: 'New API (OpenRouter)', keyName: 'NEW_API_OPENROUTER_KEY' },
  { id: 'new-api-opencode-go', name: 'New API (OpenCode Go)', keyName: 'NEW_API_OPENCODE_GO_KEY' },
];

async function discover(name, key, { signal } = {}) {
  const timeout = AbortSignal.timeout(5000);
  const response = await fetch(`${baseUrl}/models`, {
    headers: { Authorization: `Bearer ${key}` },
    redirect: 'error',
    signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
  });
  if (!response.ok) throw new Error(`${name}: HTTP ${response.status}`);
  const { data } = await response.json();
  if (!Array.isArray(data)) throw new Error(`${name}: invalid model catalog`);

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
  const failures = [];
  let registered = false;
  for (const provider of providers) {
    const key = process.env[provider.keyName];
    if (!key) continue;
    let models;
    try {
      // Print/RPC sessions need models before the interactive refresh runs.
      models = await discover(provider.name, key);
    } catch (error) {
      failures.push({ name: provider.name, error });
      continue;
    }
    pi.registerProvider(provider.id, {
      name: provider.name, baseUrl, apiKey: `$${provider.keyName}`, models,
      refreshModels: options => discover(provider.name, key, options),
    });
    registered = true;
  }
  // A rejected extension would discard successful registrations in Pi.
  if (!registered && failures.length) throw failures[0].error;
  for (const { name } of failures) console.warn(`${name}: model discovery failed`);
}
