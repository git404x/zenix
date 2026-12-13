#!/usr/bin/env bash
set -euo pipefail

PKG_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(git -C "$PKG_DIR" rev-parse --show-toplevel)
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../shared/update-lib.sh
source "${REPO_ROOT}/shared/update-lib.sh"

cd "$PKG_DIR"
require_cmds curl jq grep git

REPO=$(jq -er '.repo' spec.json)
WANTED_ASSETS=$(jq -c '[.assets[]]' spec.json)
EXISTING=$([[ -f versions.json ]] && cat versions.json || echo '{}')

resolve_release() {
  local variant="$1" cfg="$2"
  local mode raw ver
  mode=$(jq -er '.mode' <<< "$cfg")

  case "$mode" in
    releases)
      local per_page tag_regex
      per_page=$(jq -er '.perPage // 15' <<< "$cfg")
      tag_regex=$(jq -er '.tagRegex' <<< "$cfg")
      log_info "Polling ${REPO} releases (${variant})..."
      raw=$(gh_api "repos/${REPO}/releases?per_page=${per_page}" |
        jq -ce --arg re "$tag_regex" --argjson wanted "$WANTED_ASSETS" '
          [.[] | select(.prerelease == false or (.tag_name | test($re)))] | .[0] // empty |
          { tag_name, name, assets: [.assets[]? | select((.name // "") as $n | any($wanted[]; . == $n)) | {name, browser_download_url}] }
        ') || die "failed to find ${variant} release in ${REPO}"
      ver=$(jq -er '.tag_name' <<< "$raw")
      ;;
    tag)
      local tag ver_regex name
      tag=$(jq -er '.tag' <<< "$cfg")
      ver_regex=$(jq -er '.versionRegex' <<< "$cfg")
      log_info "Polling ${REPO} tag '${tag}' (${variant})..."
      raw=$(gh_api "repos/${REPO}/releases/tags/${tag}" |
        jq -ce --argjson wanted "$WANTED_ASSETS" '
          { tag_name, name, assets: [.assets[]? | select((.name // "") as $n | any($wanted[]; . == $n)) | {name, browser_download_url}] }
        ') || die "failed to fetch tag '${tag}' in ${REPO}"
      name=$(jq -er '.name // .tag_name' <<< "$raw")
      ver=$(grep -oP "$ver_regex" <<< "$name" | head -n 1 || true)
      ;;
    *)
      die "unsupported release mode '${mode}' for variant '${variant}'"
      ;;
  esac

  require_nonempty "${variant}.version" "$ver"
  jq -nc --arg ver "$ver" --argjson rel "$raw" '{ version: $ver, assets: $rel.assets }'
}

resolve_asset() {
  local variant="$1" ver="$2" assets_json="$3" nix_sys="$4" asset_name="$5"
  local url cur_ver cur_url cur_hash hash

  url=$(jq -er --arg name "$asset_name" '[.[] | select(.name == $name)] | .[0].browser_download_url' <<< "$assets_json") ||
    die "missing asset '${asset_name}' for ${variant} ${ver}"
  require_nonempty "${variant}.${nix_sys}.url" "$url"

  cur_ver=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].version // ""' <<< "$EXISTING")
  cur_url=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].url // ""' <<< "$EXISTING")
  cur_hash=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].hash // ""' <<< "$EXISTING")

  if [[ "$ver" == "$cur_ver" && "$url" == "$cur_url" ]] && validate_sri "${variant}.${nix_sys}" "$cur_hash" 2>/dev/null; then
    hash="$cur_hash"
  else
    log_info "prefetching zen ${variant} ${ver} (${nix_sys})..."
    hash=$(prefetch_sri "${variant}.${nix_sys}" "$url" unpack)
  fi

  jq -nc --arg version "$ver" --arg url "$url" --arg hash "$hash" \
    '{ version: $version, url: $url, hash: $hash }'
}

RESULT="{}"
while IFS=$'\t' read -r variant cfg; do
  resolved=$(resolve_release "$variant" "$cfg")
  ver=$(jq -er '.version' <<< "$resolved")
  assets=$(jq -c '.assets' <<< "$resolved")

  VAR_OBJ="{}"
  while IFS=$'\t' read -r nix_sys asset_name; do
    entry=$(resolve_asset "$variant" "$ver" "$assets" "$nix_sys" "$asset_name")
    VAR_OBJ=$(jq -c --arg sys "$nix_sys" --argjson val "$entry" '.[$sys] = $val' <<< "$VAR_OBJ")
  done < <(jq -r '.assets | to_entries[] | "\(.key)\t\(.value)"' spec.json)

  RESULT=$(jq -c --arg v "$variant" --argjson obj "$VAR_OBJ" '.[$v] = $obj' <<< "$RESULT")
done < <(jq -rc '.variants | to_entries[] | "\(.key)\t\(.value)"' spec.json)

INVARIANT=$(jq -r '. as $root | [.variants | keys[] as $v | $root.assets | keys[] as $s | ".\"\($v)\".\"\($s)\".hash != null"] | join(" and ")' spec.json)
atomic_write_json versions.json "$INVARIANT" <<< "$RESULT"

DIFFS=$(json_diff_summary zen "$EXISTING" versions.json)
if [[ -n "$DIFFS" ]]; then
  log_ok "Zen updated:"
  printf '  %s\n' "$DIFFS" >&2
else
  log_ok "Zen already up-to-date"
fi
