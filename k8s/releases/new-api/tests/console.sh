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
check 403 /static/js/test.js -X POST
check 404 /static/mj/image/test
check 200 /sign-in
check 200 /api/setup
check 401 /setup
check 401 /api/setup -H "Origin: $origin" --json '{'
check 403 /api/setup -H 'Origin: https://example.invalid' --json '{'
check 403 /api/user/register --json '{'
check 404 /v1/models
check 404 /v1/chat/completions --json '{}'
check 404 /v1beta/models
check 404 /pg/chat/completions --json '{}'
