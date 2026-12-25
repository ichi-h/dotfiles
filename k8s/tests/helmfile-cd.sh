#!/usr/bin/env bash
set -euo pipefail

script=$(realpath "$(dirname "$0")/../../nix/modules/k8s/helmfile-cd.sh")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" STATE_DIRECTORY="$tmp/state" CREDENTIALS_DIRECTORY="$tmp/creds"
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls"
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
[[ $* == 'exec . helmfile -e prod diff --detailed-exitcode' || $* == 'exec . helmfile -e prod apply' ]]
echo "$6" >> "$CALLS"
echo sensitive-output >&2
exit "${RESULT:-0}"
EOF
chmod +x "$tmp/bin/direnv"
run() { bash "$script" "$1" "$repo"; }
RESULT=2 run diff > "$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
[[ $(<"$CALLS") == diff ]]
grep -q 'changes detected' "$tmp/log"
! grep -q sensitive-output "$tmp/log" || exit 1
echo 'PASS: diff with changes does not apply or log rendered values'

run diff
run apply
run apply
touch unrelated
git add unrelated
git commit -qm unrelated
run apply
[[ $(<"$CALLS") == $'diff\napply' ]]
echo 'PASS: switching modes runs apply; identical k8s trees are skipped'

change() {
  echo "$1" > k8s/helmfile.yaml
  git commit -qam "$1"
}
change update
if RESULT=2 run apply; then exit 1; fi
git revert --no-edit HEAD >/dev/null
run apply
change retry
if RESULT=1 run apply; then exit 1; fi
run apply
[[ $(wc -l < "$CALLS") == 6 ]]
echo 'PASS: retry failures and reconcile reverts after partially failed applies'

change locked
flock "$STATE_DIRECTORY/deploy.lock" bash "$script" apply "$repo"
[[ $(wc -l < "$CALLS") == 6 ]]
run apply
echo 'PASS: manual lock defers deployment'

# Fail before calling direnv when the service credential is missing.
change credentials
: > "$CREDENTIALS_DIRECTORY/age-key"
if run apply; then exit 1; fi
echo fixture > "$CREDENTIALS_DIRECTORY/age-key"
[[ $(wc -l < "$CALLS") == 7 ]]
echo 'PASS: missing age key blocks execution'

touch k8s/.envrc
git add -f k8s/.envrc
git commit -qm envrc
if run apply; then exit 1; fi
mv "$repo" "$tmp/offline"
if run apply; then exit 1; fi
[[ $(wc -l < "$CALLS") == 7 ]]
echo 'PASS: refuse tracked .envrc and never deploy a stale checkout after fetch failure'
