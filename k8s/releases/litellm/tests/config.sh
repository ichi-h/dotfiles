#!/bin/sh
# Check the pi -> proxy model contract without decrypting either environment.
set -eu
cd "$(dirname "$0")/.."
pi=../opensandbox/images/pi
jq -e --slurpfile settings "$pi/settings.json" '
  $settings[0] as $s |
  $s.defaultProvider == "sandbox" and $s.defaultModel == "or-code" and
  (.providers[$s.defaultProvider] |
    .apiKey == "placeholder" and
    .baseUrl == "http://llm-gateway.litellm.svc:8080/v1" and
    .api == "openai-completions" and [.models[].id] == [$s.defaultModel, "chatgpt-code"] and
    .models[1].api == "openai-responses" and .models[1].compat.supportsMaxOutputTokens == false)
' "$pi/models.json" >/dev/null
echo 'PASS: pi defaults and gateway endpoint'

for key in '' '   '; do
  if error=$(helm template litellm ./resources --set-string "openrouter.apiKey=$key" 2>&1); then
    echo 'Expected a missing OpenRouter key to block rendering' >&2
    exit 1
  fi
  printf '%s\n' "$error" | grep -Fq 'litellm.openrouter.apiKey is required'
done
render() {
  helm template litellm ./resources --namespace litellm \
    --set-string openrouter.apiKey=fixture-only --show-only "templates/$1.yaml" --set "chatgpt.mode=${2:-disabled}"
}
render credentials | grep -q 'openrouter-api-key: "fixture-only"'
config=$(render configmap)
printf '%s\n' "$config" | grep -Fq 'model_name: or-code'
printf '%s\n' "$config" | grep -Fq 'model: openrouter/openai/gpt-4.1-mini'
printf '%s\n' "$config" | grep -Fq 'api_key: os.environ/OPENROUTER_API_KEY'
case "$config" in *fixture-only*) exit 1 ;; esac
printf '%s\n' "$config" | grep -Fq 'master_key: os.environ/LITELLM_MASTER_KEY'
echo 'PASS: required Secret and model routing without credentials in ConfigMap'

render deployment | grep -Fq '127.0.0.1'
# Login and serving must never mount the credential at the same time.
for mode in disabled login enabled; do
  manifest=$(helm template litellm ./resources --set openrouter.apiKey=fixture --set chatgpt.mode=$mode)
  deploy=$(render deployment "$mode")
  config=$(render configmap "$mode")
  if [ "$mode" = enabled ]; then
    printf '%s\n' "$config" | grep -Fq 'model: chatgpt/gpt-5.3-codex'
    printf '%s\n' "$deploy" | grep -Fq 'name: CHATGPT_TOKEN_DIR'
    printf '%s\n' "$deploy" | grep -Fq 'name: CHATGPT_ENABLED'
  else
    case "$deploy$config" in *CHATGPT_TOKEN_DIR*|*'name: CHATGPT_ENABLED'*|*'model_name: chatgpt-code'*) exit 1 ;; esac
  fi
  if [ "$mode" = login ]; then
    login=$(render login login)
    printf '%s\n' "$login" | grep -Fq 'name: CHATGPT_TOKEN_DIR'
    case "$login" in *OPENROUTER_API_KEY*|*master*|*fixture*) exit 1 ;; esac
  else
    case "$manifest" in *'kind: Pod'*) exit 1 ;; esac
  fi
  if [ "$mode" = disabled ]; then
    case "$manifest" in *PersistentVolumeClaim*) exit 1 ;; esac
  else
    printf '%s\n' "$manifest" | grep -Fq 'kind: PersistentVolumeClaim'
    test "$(printf '%s\n' "$manifest" | grep -c 'claimName: litellm-chatgpt')" = 1
  fi
done
helm template litellm ./resources --set openrouter.apiKey=fixture,chatgpt.mode=login,chatgpt.storageType=local \
  | grep -Fq 'storageClassName: standard'
if helm template litellm ./resources --set openrouter.apiKey=fixture,chatgpt.mode=typo >/dev/null 2>&1; then
  echo 'Expected an unknown ChatGPT mode to fail' >&2
  exit 1
fi
echo 'PASS: ChatGPT disabled, interactive login and serving modes'
network=$(render network)
printf '%s\n' "$network" | grep -Fq 'llm-access: enabled'
case "$network" in *4000*) exit 1 ;; esac
sandbox() {
  helm template opensandbox-resources ../opensandbox/resources --namespace opensandbox-system \
    --set apiKey=fixture,ecrReader.awsAccessKeyId=fixture,ecrReader.awsSecretAccessKey=fixture \
    --set "llmGatewayEnabled=$1"
}
base=$(sandbox false)
case "$base" in *allow-llm-gateway*) exit 1 ;; esac
sandbox true | grep -Fq 'llm-access: enabled'
echo 'PASS: opt-in sandbox policy and loopback proxy'
node --test tests/gateway.test.mjs
