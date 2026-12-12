#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

AUTH_HEADER=()
[[ -n "${GITHUB_TOKEN:-}" ]] && AUTH_HEADER=(-H "Authorization: Bearer ${GITHUB_TOKEN}")

EXISTING=$([[ -f sources.json ]] && cat sources.json || echo '{}')
OWNER=$(jq -r '.owner // "git404x"' <<< "$EXISTING")
REPO=$(jq -r '.repo // "PrismLauncher"' <<< "$EXISTING")
BRANCH="${PRISM_BRANCH:-patch}"
CUR_REV=$(jq -r '.rev // ""' <<< "$EXISTING")
CUR_HASH=$(jq -r '.hash // ""' <<< "$EXISTING")

echo "[*] Polling ${OWNER}/${REPO} (${BRANCH})..."
NEW_REV=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${AUTH_HEADER[@]}" \
  "https://api.github.com/repos/${OWNER}/${REPO}/commits/${BRANCH}" | jq -r '.sha // empty')
[[ -n "$NEW_REV" ]] || { echo "[fail] failed to resolve commit for ${OWNER}/${REPO}@${BRANCH}" >&2; exit 1; }

if [[ "$NEW_REV" == "$CUR_REV" && -n "$CUR_HASH" ]]; then
  echo "[=] PrismLauncher already at ${NEW_REV:0:8}"
  exit 0
fi

echo "  -> prefetching ${OWNER}/${REPO}@${NEW_REV:0:8}..."
URL="https://github.com/${OWNER}/${REPO}/archive/${NEW_REV}.tar.gz"
NEW_HASH=$(nix-hash --to-sri --type sha256 "$(nix-prefetch-url --unpack "$URL")")
[[ -n "$NEW_HASH" ]] || { echo "[fail] failed to compute SRI hash" >&2; exit 1; }

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

jq -n --arg owner "$OWNER" --arg repo "$REPO" --arg rev "$NEW_REV" --arg hash "$NEW_HASH" \
  '{ owner: $owner, repo: $repo, rev: $rev, hash: $hash }' > "$tmp"

jq -e '.rev != "" and .hash != ""' "$tmp" >/dev/null
mv "$tmp" sources.json
echo "[+] PrismLauncher updated to ${NEW_REV:0:8}"
