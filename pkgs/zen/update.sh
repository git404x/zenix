#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

AUTH_HEADER=()
[[ -n "${GITHUB_TOKEN:-}" ]] && AUTH_HEADER=(-H "Authorization: Bearer ${GITHUB_TOKEN}")

EXISTING=$([[ -f versions.json ]] && cat versions.json || echo '{}')

resolve_asset() {
  local variant="$1" release_json="$2" ver="$3" nix_sys="$4" asset_name="$5"
  local url cur_ver cur_url cur_hash hash

  url=$(jq -r --arg name "$asset_name" '[.assets[]? | select(.name == $name)] | .[0].browser_download_url // empty' <<< "$release_json")
  [[ -n "$url" ]] || { echo "[fail] missing asset $asset_name for $variant $ver" >&2; exit 1; }

  cur_ver=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].version // ""' <<< "$EXISTING")
  cur_url=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].url // ""' <<< "$EXISTING")
  cur_hash=$(jq -r --arg v "$variant" --arg s "$nix_sys" '.[$v][$s].hash // ""' <<< "$EXISTING")

  if [[ "$ver" == "$cur_ver" && "$url" == "$cur_url" && -n "$cur_hash" ]]; then
    hash="$cur_hash"
  else
    echo "  -> prefetching zen ${variant} ${ver} (${nix_sys})..." >&2
    hash=$(nix-hash --to-sri --type sha256 "$(nix-prefetch-url --unpack "$url")")
  fi

  jq -nc --arg version "$ver" --arg url "$url" --arg hash "$hash" \
    '{ version: $version, url: $url, hash: $hash }'
}

build_variant() {
  local variant="$1" release_json="$2" ver="$3"
  local x64 arm
  x64=$(resolve_asset "$variant" "$release_json" "$ver" "x86_64-linux" "zen.linux-x86_64.tar.xz")
  arm=$(resolve_asset "$variant" "$release_json" "$ver" "aarch64-linux" "zen.linux-aarch64.tar.xz")
  jq -nc --argjson x64 "$x64" --argjson arm "$arm" \
    '{ "x86_64-linux": $x64, "aarch64-linux": $arm }'
}

echo "[*] Polling Zen Beta releases..."
BETA_RELEASE=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${AUTH_HEADER[@]}" \
  "https://api.github.com/repos/zen-browser/desktop/releases?per_page=15" |
  jq -c '[.[] | select(.prerelease == false or (.tag_name | test("^[0-9.]+b$")))] | .[0] // empty | { tag_name, name, assets: [.assets[]? | select((.name // "") | startswith("zen.linux-")) | {name, browser_download_url}] }')
BETA_VERSION=$(jq -r '.tag_name // empty' <<< "$BETA_RELEASE")
[[ -n "$BETA_VERSION" ]] || { echo "[fail] could not resolve Zen Beta version" >&2; exit 1; }

echo "[*] Polling Zen Twilight release..."
TWILIGHT_RELEASE=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${AUTH_HEADER[@]}" \
  "https://api.github.com/repos/zen-browser/desktop/releases/tags/twilight-1" |
  jq -c '{ name, assets: [.assets[]? | select((.name // "") | startswith("zen.linux-")) | {name, browser_download_url}] }')
TWILIGHT_NAME=$(jq -r '.name // ""' <<< "$TWILIGHT_RELEASE")
TWILIGHT_VERSION=$(grep -oP '\b[0-9.]+t\b' <<< "$TWILIGHT_NAME" || echo "twilight")

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

jq -n \
  --argjson beta "$(build_variant beta "$BETA_RELEASE" "$BETA_VERSION")" \
  --argjson twilight "$(build_variant twilight "$TWILIGHT_RELEASE" "$TWILIGHT_VERSION")" \
  '{ beta: $beta, twilight: $twilight }' > "$tmp"

jq -e '.beta["x86_64-linux"].hash != "" and .beta["aarch64-linux"].hash != "" and .twilight["x86_64-linux"].hash != "" and .twilight["aarch64-linux"].hash != ""' "$tmp" >/dev/null
mv "$tmp" versions.json
echo "[+] Zen updated (Beta: $BETA_VERSION, Twilight: $TWILIGHT_VERSION)"
