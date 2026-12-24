#!/usr/bin/env bash
set -euo pipefail
umask 077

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
args=("$mode")
if [[ $mode == diff ]]; then
  args+=(--detailed-exitcode)
else
  # A failed apply can mutate the cluster even if main then reverts to the old tree.
  rm -f "$stamp"
fi
status=0
direnv exec . helmfile -e prod "${args[@]}" >/dev/null 2>&1 || status=$?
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
