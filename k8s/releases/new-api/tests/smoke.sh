#!/usr/bin/env bash
# Run manually against a trusted port-forward. The last request uses provider quota.
set +x
set -euo pipefail
if [[ $# != 2 || -z $1 || -z $2 || $1 == "$2" ]]; then
  echo "Usage: $0 ALLOWED_MODEL BLOCKED_MODEL" >&2
  exit 2
fi

unset key
IFS= read -rs -p 'New API key (not OpenRouter): ' key
echo >&2
# Only accept the API key format issued by the pinned release.
if [[ ! $key =~ ^sk-[a-zA-Z0-9]{48}$ ]]; then
  echo 'Expected a New API key.' >&2
  exit 2
fi

check() {
  local label=$1 expected=$2 path=$3 auth=$4 filter=$5 model=${6:-}
  local response status body
  local args=()
  if [[ -n $model ]]; then
    body=$(jq -nc --arg model "$model" '{model:$model,messages:[{role:"user",content:"Reply OK"}],max_tokens:64}')
    args+=(--json "$body")
  fi
  # Never put the key in curl arguments, logs, or a file.
  response=$(
    { if [[ $auth == token ]]; then printf 'Authorization: Bearer %s\n' "$key"; fi; } |
      curl -q -sS --noproxy '*' --max-time 120 -H @- "${args[@]}" \
        -w '\n%{http_code}' "http://127.0.0.1:13000$path"
  )
  status=${response##*$'\n'}
  if [[ ! $status =~ ^($expected)$ ]] || ! jq -e "$filter" <<<"${response%$'\n'*}" >/dev/null 2>&1; then
    echo "FAIL: $label (HTTP $status)" >&2
    exit 1
  fi
  echo "PASS: $label (HTTP $status)"
}

chat=/v1/chat/completions
check 'missing key' 401 "$chat" none '.error.type == "new_api_error"' "$1"
check 'blocked model' 403 "$chat" token '.error.type == "new_api_error"' "$2"
check 'admin API' '401|403' /api/channel/ token '.success == false'
check 'allowed model' 200 "$chat" token '.choices[0].message.content | strings | length > 0' "$1"
