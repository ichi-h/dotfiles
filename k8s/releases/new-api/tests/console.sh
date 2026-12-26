#!/usr/bin/env bash
# Run against the deployed HTTPS console, without credentials or valid setup data.
set -euo pipefail
origin=https://new-api.home.ichi-h.com
check() {
  local expected=$1 path=$2 status
  shift 2
  status=$(curl -q -sS --noproxy '*' --max-time 15 -o /dev/null -w '%{http_code}' "$@" "$origin$path")
  if [[ $status != "$expected" ]]; then
    echo "FAIL: $path expected $expected, got $status" >&2
    exit 1
  fi
  echo "PASS: $path ($status)"
}

check 200 /
# Verify the bundles referenced by the current build, not just its HTML shell.
html=$(curl -q -fsS --noproxy '*' --max-time 15 "$origin/")
for ext in js css; do
  assets=$(grep -oE "(src|href)=\"/[^\"]+\.$ext\"" <<<"$html" | cut -d '"' -f 2 | sort -u) || {
    echo "FAIL: no .$ext bundle found in /" >&2
    exit 1
  }
  while read -r path; do
    result=$(curl -q -sS --noproxy '*' --max-time 15 -o /dev/null -w '%{http_code} %{content_type}' "$origin$path")
    case "$ext:${result%%;*}" in
      'js:200 text/javascript'|'js:200 application/javascript'|'css:200 text/css') echo "PASS: $path ($result)" ;;
      *) echo "FAIL: $path ($result)" >&2; exit 1 ;;
    esac
  done <<<"$assets"
done
check 200 /sign-in
check 401 /v1/models
check 401 /v1/chat/completions --json '{}'

# Registration is controlled by New API, not the ingress.
curl -q -fsS --noproxy '*' --max-time 15 "$origin/api/status" |
  jq -e '.success == true and .data.setup == true and .data.register_enabled == false' >/dev/null || {
    echo 'FAIL: check New API status, initial setup and registration settings' >&2
    exit 1
  }
echo 'PASS: setup complete and registration disabled'
