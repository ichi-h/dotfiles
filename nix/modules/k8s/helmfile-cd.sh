#!/usr/bin/env bash
set -euo pipefail
umask 077

discord_webhook_url=${DISCORD_WEBHOOK_URL:-}
discord_connect_timeout=${HELMFILE_CD_DISCORD_CONNECT_TIMEOUT:-3}
discord_max_time=${HELMFILE_CD_DISCORD_MAX_TIME:-10}
unset DISCORD_WEBHOOK_URL HELMFILE_CD_DISCORD_CONNECT_TIMEOUT HELMFILE_CD_DISCORD_MAX_TIME

mode=${1:?expected diff or apply}
remote=${2:?expected repository URL}
[[ $mode == diff || $mode == apply ]] || exit 1
export SOPS_AGE_KEY_FILE="${CREDENTIALS_DIRECTORY:?}/age-key"
export GIT_TERMINAL_PROMPT=0
cd "${STATE_DIRECTORY:?}"

# Share this advisory lock with manual production deployments.
exec 9>deploy.lock
flock -n -E 75 9 || {
  rc=$?
  [[ $rc == 75 ]] || exit "$rc"
  echo 'Deployment in progress; retrying next tick'
  exit 0
}
[[ -s $SOPS_AGE_KEY_FILE && -s ${KUBECONFIG:?} ]] || { echo 'Missing credentials' >&2; exit 1; }

notify() {
  local status=$1 diff_file=$2 output_file=${3:-/dev/null} payload curl_config
  [[ -n $discord_webhook_url ]] || return 0
  if ! payload=$(jq -c -n \
    --arg status "$status" \
    --arg commit "$commit" \
    --rawfile diff "$diff_file" \
    --rawfile apply_output "$output_file" \
    'def clip($max):
      ($max / 2 | floor) as $half |
      if length > $max then
        .[:$half] + "\n...[truncated]...\n" + .[-$half:]
      else . end;
    {
      content: ("@everyone helmfile-cd apply \($status) (\($commit))\n\nDiff:\n```diff\n\($diff | clip(500))```" +
        (if $status == "failed" then "\n\nApply stdout/stderr:\n```text\n\($apply_output | clip(300))```" else "" end)),
      allowed_mentions: { parse: ["everyone"] }
    }'); then
    return 0
  fi
  curl_config="$work/curl-config-$status"
  if ! printf 'url = "%s"\n' "$discord_webhook_url" > "$curl_config"; then
    return 0
  fi
  if ! printf '%s' "$payload" | curl --silent --show-error --fail --output /dev/null \
    --config "$curl_config" \
    --connect-timeout "$discord_connect_timeout" \
    --max-time "$discord_max_time" \
    --header 'Content-Type: application/json' \
    --data-binary @- >/dev/null 2>&1; then
    return 0
  fi
}

git init -q --bare source.git
git -C source.git fetch -q --no-tags --depth=1 "$remote" '+refs/heads/main:refs/heads/main'
commit=$(git -C source.git rev-parse --verify 'refs/heads/main^{commit}')
tree=$(git -C source.git rev-parse --verify "$commit:k8s")

stamp="$STATE_DIRECTORY/last-success"
if [[ -f $stamp ]]; then
  read -r last_mode last_tree _ < "$stamp"
  if [[ $last_mode == "$mode" && $last_tree == "$tree" ]]; then
    exit 0
  fi
fi

# Only materialize k8s/. Never reuse local edits, decrypted files or direnv approvals.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/dotfiles"
git -C source.git archive "$tree" --prefix=k8s/ | tar -x -C "$work/dotfiles"
cd "$work/dotfiles/k8s"
export XDG_DATA_HOME="$work/data"
[[ ! -e .envrc && ! -L .envrc ]] || { echo 'Refusing a tracked .envrc' >&2; exit 1; }
printf '%s\n' 'use flake --no-update-lock-file' > .envrc
direnv allow .envrc

echo "$mode prod: $commit"
# Even non-Secret manifests can contain credentials. Keep rendered output out of journald.
status=0
apply_ran=0
if [[ $mode == diff ]]; then
  direnv exec . helmfile -e prod diff --detailed-exitcode >/dev/null 2>&1 || status=$?
else
  # A failed apply can mutate the cluster even if main then reverts to the old tree.
  rm -f "$stamp"
  diff_output="$work/diff-output"
  direnv exec . helmfile -e prod diff --detailed-exitcode >"$diff_output" 2>&1 || status=$?
  if [[ $status == 2 ]]; then
    apply_ran=1
    notify started "$diff_output"
    status=0
    apply_output="$work/apply-output"
    direnv exec . helmfile -e prod apply >"$apply_output" 2>&1 || status=$?
    if [[ $status != 0 ]]; then
      notify failed "$diff_output" "$apply_output"
    fi
  elif [[ $status != 0 ]]; then
    echo "diff failed ($status)" >&2
    exit "$status"
  fi
fi
if [[ $mode == diff && $status == 2 ]]; then
  echo 'changes detected'
elif [[ $status != 0 ]]; then
  echo "$mode failed ($status)" >&2
  exit "$status"
else
  echo "$mode succeeded"
fi
printf '%s %s %s\n' "$mode" "$tree" "$commit" > "$stamp.new"
mv "$stamp.new" "$stamp"
if [[ $mode == apply && $apply_ran == 1 && $status == 0 ]]; then
  notify succeeded "$diff_output"
fi
