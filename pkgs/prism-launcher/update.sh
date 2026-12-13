#!/usr/bin/env bash
set -euo pipefail

PKG_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(git -C "$PKG_DIR" rev-parse --show-toplevel)
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../shared/update-lib.sh
source "${REPO_ROOT}/shared/update-lib.sh"

cd "$PKG_DIR"
require_cmds curl jq git

OWNER=$(jq -er '.owner' spec.json)
REPO=$(jq -er '.repo' spec.json)
BRANCH=$(jq -er '.branch' spec.json)
EXISTING=$([[ -f sources.json ]] && cat sources.json || echo '{}')

log_info "Polling ${OWNER}/${REPO} (${BRANCH})..."
COMMIT_JSON=$(gh_api "repos/${OWNER}/${REPO}/commits/${BRANCH}")
NEW_REV=$(jq -er '.sha' <<< "$COMMIT_JSON")
COMMIT_DATE=$(jq -er '.commit.committer.date[0:10]' <<< "$COMMIT_JSON")
require_nonempty "prism-launcher.rev" "$NEW_REV"

TAG_VER=$(gh_api "repos/${OWNER}/${REPO}/tags?per_page=10" |
  jq -r --arg rev "$NEW_REV" '[.[] | select(.commit.sha == $rev)] | .[0].name // empty')
NEW_VER="${TAG_VER:-unstable-${COMMIT_DATE}-${NEW_REV:0:8}}"
require_nonempty "prism-launcher.version" "$NEW_VER"

CUR_OWNER=$(jq -r '.owner // ""' <<< "$EXISTING")
CUR_REPO=$(jq -r '.repo // ""' <<< "$EXISTING")
CUR_REV=$(jq -r '.rev // ""' <<< "$EXISTING")
CUR_VER=$(jq -r '.version // ""' <<< "$EXISTING")
CUR_HASH=$(jq -r '.hash // ""' <<< "$EXISTING")

if [[ "$OWNER" == "$CUR_OWNER" && "$REPO" == "$CUR_REPO" && "$NEW_REV" == "$CUR_REV" && "$NEW_VER" == "$CUR_VER" ]] &&
  validate_sri "prism-launcher" "$CUR_HASH" 2>/dev/null; then
  log_ok "PrismLauncher already at ${NEW_VER} (${NEW_REV:0:8})"
  exit 0
fi

if [[ "$OWNER" == "$CUR_OWNER" && "$REPO" == "$CUR_REPO" && "$NEW_REV" == "$CUR_REV" ]] &&
  validate_sri "prism-launcher" "$CUR_HASH" 2>/dev/null; then
  NEW_HASH="$CUR_HASH"
else
  log_info "prefetching ${OWNER}/${REPO} ${NEW_VER} (${NEW_REV:0:8})..."
  URL="https://github.com/${OWNER}/${REPO}/archive/${NEW_REV}.tar.gz"
  NEW_HASH=$(prefetch_sri "prism-launcher" "$URL" unpack)
fi

jq -nc \
  --arg owner "$OWNER" \
  --arg repo "$REPO" \
  --arg version "$NEW_VER" \
  --arg rev "$NEW_REV" \
  --arg hash "$NEW_HASH" \
  '{ owner: $owner, repo: $repo, version: $version, rev: $rev, hash: $hash }' |
  atomic_write_json sources.json '.owner != "" and .repo != "" and .version != "" and .rev != "" and .hash != ""'

DIFFS=$(json_diff_summary prism-launcher "$EXISTING" sources.json)
if [[ -n "$DIFFS" ]]; then
  log_ok "PrismLauncher updated:"
  printf '  %s\n' "$DIFFS" >&2
else
  log_ok "PrismLauncher metadata refreshed (${NEW_VER})"
fi
