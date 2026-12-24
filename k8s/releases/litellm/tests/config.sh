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
    .api == "openai-completions" and [.models[].id] == [$s.defaultModel])
' "$pi/models.json" >/dev/null
echo 'PASS: pi defaults and gateway endpoint'

if helm template litellm ./resources > /dev/null 2>&1; then
  echo 'Expected a missing OpenRouter key to block rendering' >&2
  exit 1
fi
render() {
  helm template litellm ./resources --namespace litellm \
    --set-string openrouter.apiKey=fixture-only --show-only "templates/$1.yaml"
}
render credentials | grep -q 'openrouter-api-key: "fixture-only"'
config=$(render configmap)
printf '%s\n' "$config" | grep -Fq 'model_name: or-code'
printf '%s\n' "$config" | grep -Fq 'model: openrouter/openai/gpt-4.1-mini'
printf '%s\n' "$config" | grep -Fq 'api_key: os.environ/OPENROUTER_API_KEY'
case "$config" in *fixture-only*) exit 1 ;; esac
echo 'PASS: required Secret and model routing without credentials in ConfigMap'
