#!/usr/bin/env bash
set -euo pipefail

PKG_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(git -C "$PKG_DIR" rev-parse --show-toplevel)
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../shared/update-lib.sh
source "${REPO_ROOT}/shared/update-lib.sh"

cd "$PKG_DIR"
require_cmds curl jq nix-hash sed awk git

REPO=$(jq -er '.repo' spec.json)
MAX_PAGES=$(jq -er '.maxPages // 3' spec.json)
EXISTING=$([[ -f versions.json ]] && cat versions.json || echo '{}')

PREFIXES_JSON=$(jq -c '[.variants[]]' spec.json)
ARCHES_JSON=$(jq -c '[.platforms[]]' spec.json)

fetch_releases() {
  local page out="[]" chunk
  for ((page = 1; page <= MAX_PAGES; page++)); do
    chunk=$(gh_api "repos/${REPO}/releases?per_page=100&page=${page}" |
      jq -c --argjson prefixes "$PREFIXES_JSON" --argjson arches "$ARCHES_JSON" '
        [ .[].assets[]?
          | select((.name // "") as $n |
              any($prefixes[]; . as $p | ($n | startswith($p))) and
              any($arches[]; . as $a | ($n | endswith("_" + $a + ".deb"))))
          | { name, browser_download_url }
        ]
      ')
    out=$(jq -sc '.[0] + .[1]' <(echo "$out") <(echo "$chunk"))

    if jq -e --argjson prefixes "$PREFIXES_JSON" --argjson arches "$ARCHES_JSON" '
      . as $assets |
      all($prefixes[]; . as $p |
        all($arches[]; . as $a | any($assets[]; .name | startswith($p) and endswith("_" + $a + ".deb"))))
    ' <<< "$out" >/dev/null; then
      break
    fi
  done
  echo "$out"
}

resolve_entry() {
  local pkg="$1" prefix="$2" nix_sys="$3" deb_arch="$4"
  local asset ver url cur_url cur_hash hex hash

  asset=$(jq -c --arg p "$prefix" --arg a "_${deb_arch}.deb" '
    [.[] | select(.name | startswith($p) and endswith($a))] | .[0] // empty
  ' <<< "$ASSETS")
  [[ -n "$asset" ]] || die "missing .deb asset for ${pkg} (${nix_sys}) with prefix '${prefix}'"

  ver=$(jq -er '.name' <<< "$asset" | sed -E "s/.*_([0-9.]+)_${deb_arch}\\.deb/\\1/")
  url=$(jq -er '.browser_download_url' <<< "$asset")
  require_nonempty "${pkg}.${nix_sys}.version" "$ver"
  require_nonempty "${pkg}.${nix_sys}.url" "$url"

  cur_url=$(jq -r --arg pkg "$pkg" --arg sys "$nix_sys" '.[$pkg][$sys].url // ""' <<< "$EXISTING")
  cur_hash=$(jq -r --arg pkg "$pkg" --arg sys "$nix_sys" '.[$pkg][$sys].hash // ""' <<< "$EXISTING")

  if [[ "$url" == "$cur_url" ]] && validate_sri "${pkg}.${nix_sys}" "$cur_hash" 2>/dev/null; then
    hash="$cur_hash"
  else
    log_info "hashing ${pkg} ${ver} (${nix_sys})..."
    hex=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${url}.sha256" 2>/dev/null | awk 'NR==1 {print $1}' || true)
    if [[ "$hex" =~ ^[0-9a-fA-F]{64}$ ]]; then
      hash=$(sha256_hex_to_sri "${pkg}.${nix_sys}" "$hex")
    else
      hash=$(prefetch_sri "${pkg}.${nix_sys}" "$url" flat)
    fi
  fi

  jq -nc --arg version "$ver" --arg url "$url" --arg hash "$hash" \
    '{ version: $version, url: $url, hash: $hash }'
}

log_info "Polling ${REPO} releases..."
ASSETS=$(fetch_releases)

RESULT="{}"
while IFS=$'\t' read -r pkg prefix; do
  VAR_OBJ="{}"
  while IFS=$'\t' read -r nix_sys deb_arch; do
    entry=$(resolve_entry "$pkg" "$prefix" "$nix_sys" "$deb_arch")
    VAR_OBJ=$(jq -c --arg sys "$nix_sys" --argjson val "$entry" '.[$sys] = $val' <<< "$VAR_OBJ")
  done < <(jq -r '.platforms | to_entries[] | "\(.key)\t\(.value)"' spec.json)
  RESULT=$(jq -c --arg pkg "$pkg" --argjson obj "$VAR_OBJ" '.[$pkg] = $obj' <<< "$RESULT")
done < <(jq -r '.variants | to_entries[] | "\(.key)\t\(.value)"' spec.json)

INVARIANT=$(jq -r '. as $root | [.variants | keys[] as $v | $root.platforms | keys[] as $s | ".\"\($v)\".\"\($s)\".hash != null"] | join(" and ")' spec.json)
atomic_write_json versions.json "$INVARIANT" <<< "$RESULT"

DIFFS=$(json_diff_summary brave "$EXISTING" versions.json)
if [[ -n "$DIFFS" ]]; then
  log_ok "Brave updated:"
  printf '  %s\n' "$DIFFS" >&2
else
  log_ok "Brave already up-to-date"
fi
