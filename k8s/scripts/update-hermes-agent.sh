#!/bin/sh
set -eu

usage() {
  cat <<'EOF'
Usage: update-hermes-agent.sh
       update-hermes-agent.sh --write

Without arguments, show the current and latest image tags and digests.
--write: Update image.tag in base-values.yaml without deploying.
EOF
}

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

case $# in
  0) ;;
  1)
    case $1 in
      -h|--help) usage; exit 0 ;;
      --write) ;;
      *) usage >&2; exit 2 ;;
    esac ;;
  *) usage >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
values=releases/hermes-agent/base-values.yaml

image_tag() {
  awk -v pin="$1" '
    /^[^[:space:]#]/ { in_image = ($0 ~ /^image:[[:space:]]*$/) }
    in_image && /^  tag:[[:space:]]/ {
      count++
      if (pin != "") print "  tag: " pin
      else { sub(/^  tag:[[:space:]]*/, ""); print }
      next
    }
    pin != "" { print }
    END { if (count != 1) exit 1 }
  ' "$values"
}

current=$(image_tag '') || die "Could not identify a single image.tag in $values."
release=$(curl -fsSL --retry 2 --max-time 30 https://api.github.com/repos/NousResearch/hermes-agent/releases/latest)
tag=$(printf '%s\n' "$release" | jq -er '.tag_name | strings | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))') || die 'Could not determine the latest release tag.'

auth=$(curl -fsSL --retry 2 --max-time 30 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:nousresearch/hermes-agent:pull')
token=$(printf '%s\n' "$auth" | jq -er '.token | strings | select(length > 0)')
headers=$(curl -fsS --retry 2 --max-time 30 -o /dev/null -D - \
  -H "Authorization: Bearer $token" \
  -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
  "https://registry-1.docker.io/v2/nousresearch/hermes-agent/manifests/$tag") || die "Could not fetch the Docker Hub image for $tag."
digest=$(printf '%s\n' "$headers" | awk '
  tolower($1) == "docker-content-digest:" { sub(/\r$/, "", $2); print $2; count++ }
  END { if (count != 1) exit 1 }
') || die 'Could not determine a single image digest.'
printf '%s\n' "$digest" | LC_ALL=C grep -Eq '^sha256:[a-f0-9]{64}$' || die 'Invalid image digest.'
pin=$tag@$digest

printf 'Current: %s\nLatest: %s\n' "$current" "$pin"
[ "$#" -ne 0 ] || exit 0

if [ "$current" != "$pin" ]; then
  tmp=$(mktemp "$values.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  trap 'exit 1' HUP INT TERM
  cp -p "$values" "$tmp"
  image_tag "$pin" > "$tmp" || die "Could not update image.tag in $values."
  mv -f "$tmp" "$values"
  printf 'Updated: %s (image.tag)\n' "$values"
else
  printf 'No changes: %s (image.tag)\n' "$values"
fi

