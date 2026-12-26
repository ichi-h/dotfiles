#!/usr/bin/env bash
set -euo pipefail

script=$(realpath "$(dirname "$0")/../../nix/modules/k8s/helmfile-cd.sh")
formatter=$(dirname "$script")/helmfile-discord.mjs
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" STATE_DIRECTORY="$tmp/state" CREDENTIALS_DIRECTORY="$tmp/creds"
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" NOTIFICATIONS="$tmp/notifications" EVENTS="$tmp/events"
export CURL_ARGS="$tmp/curl-args" CURL_CONFIGS="$tmp/curl-configs"
export CURL_TIMEOUTS="$tmp/curl-timeouts" CURL_STAMPS="$tmp/curl-stamps"
mkdir -p "$HOME" "$STATE_DIRECTORY" "$CREDENTIALS_DIRECTORY" "$tmp/bin"
echo fixture > "$CREDENTIALS_DIRECTORY/age-key"
echo fixture > "$tmp/config"
export KUBECONFIG="$tmp/config"
repo="$tmp/origin"
git init -q -b main "$repo"
cd "$repo"
git config user.name test
git config user.email test@example.org
mkdir k8s
touch k8s/{flake.nix,flake.lock,helmfile.yaml}
git add .
git commit -qm initial

# Keep the real Git transport and checkout; replace only the cluster-facing boundary.
cat > "$tmp/bin/direnv" <<'EOF'
#!/usr/bin/env bash
set -eu
[[ $PWD == */dotfiles/k8s && -f .envrc && -f helmfile.yaml ]]
[[ $SOPS_AGE_KEY_FILE == "$CREDENTIALS_DIRECTORY/age-key" ]]
if [[ $1 == allow ]]; then exit 0; fi
if [[ -n ${DISCORD_WEBHOOK_URL+x} ]]; then echo WEBHOOK_ENV_LEAK >&2; exit 97; fi
[[ $* == 'exec . helmfile -e prod diff --detailed-exitcode' || $* == 'exec . helmfile -e prod apply' ]]
action=$6
echo "$action" >> "$CALLS"
echo "helmfile:$action" >> "$EVENTS"
case $action in
  diff)
    printf '%s\n' "${DIFF_OUTPUT:-sensitive-output}"
    printf '%s\n' "${DIFF_ERROR_OUTPUT:-sensitive-output}" >&2
    exit "${RESULT_DIFF:-${RESULT:-0}}"
    ;;
  apply)
    printf '%s\n' "${APPLY_OUTPUT:-sensitive-output}"
    printf '%s\n' "${APPLY_ERROR_OUTPUT:-sensitive-output}" >&2
    exit "${RESULT_APPLY:-${RESULT:-0}}"
    ;;
esac
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -eu
payload=
connect_timeout=
max_time=
printf '%s\n' "$*" >> "$CURL_ARGS"
while (($#)); do
  case $1 in
    --data-binary)
      if [[ $2 == @- ]]; then
        payload=$(cat)
      else
        payload=$2
      fi
      shift 2
      ;;
    --config)
      printf '%s\n' "$2" >> "$CURL_CONFIGS"
      shift 2
      ;;
    --connect-timeout)
      connect_timeout=$2
      shift 2
      ;;
    --max-time)
      max_time=$2
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
printf '%s\n' "$payload" >> "$NOTIFICATIONS"
echo notify >> "$EVENTS"
printf 'connect=%s max=%s\n' "$connect_timeout" "$max_time" >> "$CURL_TIMEOUTS"
if [[ -f $STATE_DIRECTORY/last-success ]]; then
  echo yes >> "$CURL_STAMPS"
else
  echo no >> "$CURL_STAMPS"
fi
if [[ ${CURL_SLEEP:-0} != 0 ]]; then
  python3 - "$max_time" "$CURL_SLEEP" <<'PY'
import sys, time
max_time = float(sys.argv[1]) if sys.argv[1] else 0
requested = float(sys.argv[2])
time.sleep(min(requested, max_time) if max_time else min(requested, 2.0))
if requested > max_time:
    sys.exit(28)
PY
fi
exit "${CURL_RESULT:-0}"
EOF
chmod +x "$tmp/bin/direnv" "$tmp/bin/curl"
run() { bash "$script" "$1" "$repo" "$formatter"; }
RESULT=2 run diff > "$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
[[ $(<"$CALLS") == diff ]]
grep -q 'changes detected' "$tmp/log"
! grep -q sensitive-output "$tmp/log" || exit 1
echo 'PASS: diff with changes does not apply or log rendered values'

run diff
RESULT_DIFF=2 run apply
run apply
touch unrelated
git add unrelated
git commit -qm unrelated
run apply
[[ $(<"$CALLS") == $'diff\ndiff\napply' ]] || {
  echo 'FAIL: apply did not pre-diff when webhook was unset' >&2
  exit 1
}
echo 'PASS: switching modes runs apply; identical k8s trees are skipped'

change() {
  echo "$1" > k8s/helmfile.yaml
  git commit -qam "$1"
}
change update
if RESULT=2 run apply; then exit 1; fi
git revert --no-edit HEAD >/dev/null
RESULT_DIFF=2 run apply
change retry
if RESULT_DIFF=2 RESULT_APPLY=1 run apply; then exit 1; fi
RESULT_DIFF=2 run apply
[[ $(wc -l < "$CALLS") == 11 ]]
echo 'PASS: retry failures and reconcile reverts after partially failed applies'

change locked
flock "$STATE_DIRECTORY/deploy.lock" bash "$script" apply "$repo" "$formatter"
[[ $(wc -l < "$CALLS") == 11 ]]
RESULT_DIFF=2 run apply
echo 'PASS: manual lock defers deployment'

# Fail before calling direnv when the service credential is missing.
change credentials
: > "$CREDENTIALS_DIRECTORY/age-key"
if run apply; then exit 1; fi
echo fixture > "$CREDENTIALS_DIRECTORY/age-key"
[[ $(wc -l < "$CALLS") == 13 ]]
echo 'PASS: missing age key blocks execution'

touch k8s/.envrc
git add -f k8s/.envrc
git commit -qm envrc
if run apply; then exit 1; fi
mv "$repo" "$tmp/offline"
if run apply; then exit 1; fi
[[ $(wc -l < "$CALLS") == 13 ]]
echo 'PASS: refuse tracked .envrc and never deploy a stale checkout after fetch failure'


# Notifications use only the curl mock and a non-routable dummy URL.
mv "$tmp/offline" "$repo"
cd "$repo"
git rm -q k8s/.envrc
git commit -qm remove-envrc
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
: > "$CURL_ARGS"
: > "$CURL_CONFIGS"
export DISCORD_WEBHOOK_URL='https://discord.invalid/api/webhooks/test'
noise=$(printf 'No affected releases\n%.0s' {1..80})
export DIFF_OUTPUT="$noise
"$'\033[33mprod, api, Deployment (apps) has changed:\033[0m\n-   replicas: 1\n+   replicas: 2'"
prod, credentials, Secret (v1) has been added:
+ password: sensitive-output
prod, old, Service (v1) has been removed:
prod, config, ConfigMap (v1) changed ownership:
Affected releases are:
  backend (chart) UPDATED
$noise"
export APPLY_OUTPUT='apply succeeded output'
export RESULT_DIFF=2 RESULT_APPLY=0
if ! run apply > "$tmp/log" 2>&1; then
  echo 'FAIL: webhook URL was inherited by helmfile' >&2
  exit 1
fi
[[ $(<"$CALLS") == $'diff\napply' ]] || {
  echo 'FAIL: apply with changes did not run diff before apply' >&2
  exit 1
}
[[ $(<"$EVENTS") == $'helmfile:diff\nnotify\nhelmfile:apply\nnotify' ]] || {
  echo 'FAIL: apply start/result notifications are missing or out of order' >&2
  exit 1
}
jq -s -e '
  length == 2 and
  (.[0].content | contains("started")) and
  (.[1].content | contains("succeeded")) and
  all(.[]; (.content | startswith("@everyone")) and
           (.content | contains("backend UPDATED")) and
           (.content | contains("+1 ~2 -1")) and
           (.content | contains("~ prod ConfigMap/config (ownership)")) and
           (.content | contains("~ prod Deployment/api (replicas)")) and
           (.content | contains("+ prod Secret/credentials")) and
           (.content | contains("- prod Service/old")) and
           (.content | test("No affected|sensitive-output|\u001b") | not) and
           (.allowed_mentions.parse == ["everyone"]))
' "$NOTIFICATIONS" >/dev/null || {
  echo 'FAIL: success notifications do not contain the mention, allowed_mentions, and diff' >&2
  exit 1
}
! grep -q sensitive-output "$tmp/log" || exit 1
! grep -q 'Deployment/api' "$tmp/log" || exit 1
grep -q -- '--data-binary @-' "$CURL_ARGS" || {
  echo 'FAIL: notification payload was not sent over stdin' >&2
  exit 1
}
! grep -F "$DISCORD_WEBHOOK_URL" "$CURL_ARGS" >/dev/null || {
  echo 'FAIL: webhook URL appeared in curl argv' >&2
  exit 1
}
! grep -F 'Deployment/api' "$CURL_ARGS" >/dev/null || {
  echo 'FAIL: diff payload appeared in curl argv' >&2
  exit 1
}
[[ -s $CURL_CONFIGS ]] || { echo 'FAIL: curl config was not used for the URL' >&2; exit 1; }
while IFS= read -r config; do
  [[ ! -e $config ]] || { echo 'FAIL: curl config was not cleaned up' >&2; exit 1; }
done < "$CURL_CONFIGS"
echo 'PASS: apply with changes notifies start and success with diff and everyone mention'


change failure
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export DIFF_OUTPUT='prod, diff-on-failure, ConfigMap (v1) has changed:'
export APPLY_OUTPUT=$'apply "stdout" \\path'
export APPLY_ERROR_OUTPUT=$'apply stderr\nsecond line'
export RESULT_DIFF=2 RESULT_APPLY=1
if run apply > "$tmp/log" 2>&1; then
  echo 'FAIL: apply failure returned success' >&2
  exit 1
else
  rc=$?
fi
[[ $rc == 1 ]] || { echo 'FAIL: apply exit status was not preserved' >&2; exit 1; }
[[ $(<"$EVENTS") == $'helmfile:diff\nnotify\nhelmfile:apply\nnotify' ]] || {
  echo 'FAIL: apply failure notification is missing' >&2
  exit 1
}
jq -s -e '
  length == 2 and
  (.[1].content | contains("failed")) and
  (.[1].content | contains("~ prod ConfigMap/diff-on-failure")) and
  (.[1].content | contains("apply \"stdout\" \\path")) and
  (.[1].content | contains("apply stderr\nsecond line"))
' "$NOTIFICATIONS" >/dev/null || {
  echo 'FAIL: failure notification does not contain diff and apply stdout/stderr' >&2
  exit 1
}
! grep -q 'diff-on-failure\|apply "stdout"\|apply stderr' "$tmp/log" || exit 1
echo 'PASS: failed apply notifies with diff and captured stdout/stderr'


change no-changes
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export RESULT_DIFF=0 RESULT_APPLY=0 CURL_RESULT=0
run apply > "$tmp/log" 2>&1
run apply >> "$tmp/log" 2>&1
[[ $(<"$CALLS") == diff ]] || { echo 'FAIL: no-diff apply ran helmfile apply or skipped retry stamp' >&2; exit 1; }
[[ ! -s $NOTIFICATIONS ]] || { echo 'FAIL: no-diff apply sent a notification' >&2; exit 1; }
echo 'PASS: no-diff apply neither applies nor notifies and records success'

change diff-error
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export RESULT_DIFF=1 RESULT_APPLY=0
for attempt in 1 2; do
  if run apply > "$tmp/log" 2>&1; then
    echo 'FAIL: diff error returned success' >&2
    exit 1
  else
    rc=$?
  fi
  [[ $rc == 1 ]] || { echo 'FAIL: diff error status was not preserved' >&2; exit 1; }
done
[[ $(<"$CALLS") == $'diff\ndiff' ]] || { echo 'FAIL: diff error ran apply or was not retried' >&2; exit 1; }
[[ ! -s $NOTIFICATIONS ]] || { echo 'FAIL: diff error sent a notification' >&2; exit 1; }
echo 'PASS: diff errors never apply or notify and are retried'

change notification-outage
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export RESULT_DIFF=2 RESULT_APPLY=0 CURL_RESULT=1
run apply > "$tmp/log" 2>&1
run apply >> "$tmp/log" 2>&1
[[ $(<"$CALLS") == $'diff\napply' ]] || { echo 'FAIL: notification failure changed success stamp behavior' >&2; exit 1; }
echo 'PASS: notification failures do not prevent apply or its success stamp'

change notification-outage-failure
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export RESULT_DIFF=2 RESULT_APPLY=1 CURL_RESULT=1
if run apply > "$tmp/log" 2>&1; then
  echo 'FAIL: notification failure hid apply failure' >&2
  exit 1
else
  rc=$?
fi
[[ $rc == 1 ]] || { echo 'FAIL: notification failure replaced apply status' >&2; exit 1; }
echo 'PASS: notification failures preserve apply failure status'

change without-webhook
unset DISCORD_WEBHOOK_URL
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export RESULT_DIFF=2 RESULT_APPLY=0 CURL_RESULT=0
run apply > "$tmp/log" 2>&1
[[ $(<"$CALLS") == $'diff\napply' ]] || { echo 'FAIL: unset webhook changed conditional apply flow' >&2; exit 1; }
[[ ! -s $NOTIFICATIONS ]] || { echo 'FAIL: unset webhook invoked curl' >&2; exit 1; }
echo 'PASS: unset webhook skips notifications and preserves conditional apply'

printf 'unknown sensitive-output\n' > "$tmp/unknown"
node "$formatter" started fixture "$tmp/unknown" | jq -e '
  (.content | contains("Resource details unavailable")) and
  (.content | contains("sensitive-output") | not)' >/dev/null
echo 'PASS: unknown diff formats do not expose raw output'

change truncation
export DISCORD_WEBHOOK_URL='https://discord.invalid/api/webhooks/test'
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
export DIFF_OUTPUT
DIFF_OUTPUT=$(python3 -c 'for i in range(200): print(f"prod, web-{i}, Deployment (apps) has changed:")')
export APPLY_OUTPUT
APPLY_OUTPUT=$(python3 -c 'print("😀" * 1000)')
export APPLY_ERROR_OUTPUT='failure-detail'
export RESULT_DIFF=2 RESULT_APPLY=1 CURL_RESULT=0
if run apply > "$tmp/log" 2>&1; then exit 1; fi
python3 - "$NOTIFICATIONS" <<'PY' || {
import json, sys
with open(sys.argv[1]) as f:
    payloads = [json.loads(line) for line in f if line.strip()]
assert len(payloads) == 2
for payload in payloads:
    content = payload["content"]
    utf16_length = len(content.encode("utf-16-le")) // 2
    assert utf16_length <= 2000, utf16_length
    assert "Diff: +0 ~200 -0" in content
    shown = content.count("~ prod Deployment/web-")
    assert 0 < shown < 200 and f"... {200 - shown} more" in content
assert "[truncated]" in payloads[1]["content"]
assert "Apply stdout/stderr:" in payloads[1]["content"]
assert "failure-detail" in payloads[1]["content"]
PY
  echo 'FAIL: notifications exceed Discord limit or lose truncated sections' >&2
  exit 1
}
echo 'PASS: notifications safely truncate UTF-16 content and retain failure sections'


module=$(realpath "$(dirname "$script")/helmfile-cd.nix")
secrets=$(realpath "$(dirname "$script")/../../impurelibs/secrets.nix")
envrc_example=$(realpath "$(dirname "$script")/../../.envrc.example")
if ! grep -q 'DISCORD_WEBHOOK_URL = impurelibs.secrets.discord-webhook-url;' "$module" ||
  ! grep -q 'discord-webhook-url = getEnvWrapper' "$secrets" ||
  ! grep -q 'key = "DISCORD_WEBHOOK_URL";' "$secrets" ||
  ! grep -q "export DISCORD_WEBHOOK_URL=''" "$envrc_example"; then
  echo 'FAIL: Nix webhook environment wiring is missing' >&2
  exit 1
fi
for package in curl nodejs; do
  grep -Eq "^[[:space:]]+$package$" "$module" || {
    echo "FAIL: helmfile-cd unit lacks $package" >&2
    exit 1
  }
done
echo 'PASS: Nix wires the webhook environment and notification dependencies'


change hanging-start-notification
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
: > "$CURL_ARGS"
: > "$CURL_CONFIGS"
: > "$CURL_TIMEOUTS"
: > "$CURL_STAMPS"
export DIFF_OUTPUT='diff-with-hanging-start'
export RESULT_DIFF=2 RESULT_APPLY=0 CURL_RESULT=0 CURL_SLEEP=30
export HELMFILE_CD_DISCORD_CONNECT_TIMEOUT=0.05 HELMFILE_CD_DISCORD_MAX_TIME=0.05
start_time=$(python3 -c 'import time; print(time.monotonic())')
run apply > "$tmp/log" 2>&1
python3 - "$start_time" <<'PY' || {
import sys, time
elapsed = time.monotonic() - float(sys.argv[1])
assert elapsed < 1.0, elapsed
PY
  echo 'FAIL: hanging start notification delayed apply despite timeout override' >&2
  exit 1
}
[[ $(<"$CALLS") == $'diff\napply' ]] || { echo 'FAIL: hanging start notification prevented apply' >&2; exit 1; }
[[ $(wc -l < "$CURL_TIMEOUTS") == 2 ]]
! grep -Fvx 'connect=0.05 max=0.05' "$CURL_TIMEOUTS" >/dev/null || {
  echo 'FAIL: curl connect/max timeouts were not applied' >&2
  exit 1
}
echo 'PASS: hanging start notification times out and apply proceeds promptly'

change hanging-success-notification
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
: > "$CURL_ARGS"
: > "$CURL_CONFIGS"
: > "$CURL_TIMEOUTS"
: > "$CURL_STAMPS"
export RESULT_DIFF=2 RESULT_APPLY=0 CURL_RESULT=0 CURL_SLEEP=30
run apply > "$tmp/log" 2>&1
run apply >> "$tmp/log" 2>&1
[[ $(<"$CALLS") == $'diff\napply' ]] || { echo 'FAIL: hanging success notification lost stamp and caused reapply' >&2; exit 1; }
[[ $(<"$CURL_STAMPS") == $'no\nyes' ]] || {
  echo 'FAIL: success stamp was not committed before result notification' >&2
  exit 1
}
echo 'PASS: success stamp precedes hanging notification and prevents reapply'

change hanging-failure-notification
: > "$CALLS"
: > "$NOTIFICATIONS"
: > "$EVENTS"
: > "$CURL_ARGS"
: > "$CURL_CONFIGS"
: > "$CURL_TIMEOUTS"
: > "$CURL_STAMPS"
export RESULT_DIFF=2 RESULT_APPLY=1 CURL_RESULT=0 CURL_SLEEP=30
if run apply > "$tmp/log" 2>&1; then
  echo 'FAIL: hanging failure notification hid apply failure' >&2
  exit 1
else
  rc=$?
fi
[[ $rc == 1 ]] || { echo 'FAIL: hanging failure notification replaced apply status' >&2; exit 1; }
[[ ! -f $STATE_DIRECTORY/last-success ]] || { echo 'FAIL: failed apply wrote success stamp' >&2; exit 1; }
echo 'PASS: hanging failure notification preserves apply failure status'
unset CURL_SLEEP
