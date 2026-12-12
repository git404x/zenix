#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

AUTH_HEADER=()
[[ -n "${GITHUB_TOKEN:-}" ]] && AUTH_HEADER=(-H "Authorization: Bearer ${GITHUB_TOKEN}")

fetch_releases() {
  local page out="[]"
  for page in 1 2 3; do
    local chunk
    chunk=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${AUTH_HEADER[@]}" \
      "https://api.github.com/repos/brave/brave-browser/releases?per_page=100&page=${page}" |
      jq -c '[.[].assets[]? | select((.name // "") | (endswith("_amd64.deb") or endswith("_arm64.deb")) and (startswith("brave-browser_") or startswith("brave-browser-beta_") or startswith("brave-origin_") or startswith("brave-origin-beta_"))) | {name, browser_download_url}]')
    out=$(jq -sc '.[0] + .[1]' <(echo "$out") <(echo "$chunk"))
    # stop paginating once all 4 linux prefixes exist across both amd64 & arm64
    if jq -e '
      . as $assets |
      ["brave-browser_", "brave-browser-beta_", "brave-origin_", "brave-origin-beta_"] | all(. as $p |
        ["amd64", "arm64"] | all(. as $a | any($assets[]; .name | startswith($p) and endswith("_" + $a + ".deb")))
      )' <<< "$out" >/dev/null; then
      break
    fi
  done
  echo "$out"
}

echo "[*] Polling Brave releases..."
RELEASES=$(fetch_releases)
EXISTING=$([[ -f versions.json ]] && cat versions.json || echo '{}')

resolve_entry() {
  local pkg="$1" prefix="$2" nix_sys="$3" deb_arch="$4"
  local asset ver url cur_url cur_hash hex hash

  asset=$(jq -c --arg p "$prefix" --arg a "_${deb_arch}.deb" '
    [.[] | select(.name | startswith($p) and endswith($a))] | .[0] // empty
  ' <<< "$RELEASES")

  if [[ -z "$asset" ]]; then
    # preserve prior entry if upstream omitted this arch on the latest release
    jq -c --arg pkg "$pkg" --arg sys "$nix_sys" '.[$pkg][$sys] // empty' <<< "$EXISTING"
    return 0
  fi

  ver=$(jq -r '.name' <<< "$asset" | sed -E "s/.*_([0-9.]+)_${deb_arch}\\.deb/\\1/")
  url=$(jq -r '.browser_download_url' <<< "$asset")

  cur_url=$(jq -r --arg pkg "$pkg" --arg sys "$nix_sys" '.[$pkg][$sys].url // ""' <<< "$EXISTING")
  cur_hash=$(jq -r --arg pkg "$pkg" --arg sys "$nix_sys" '.[$pkg][$sys].hash // ""' <<< "$EXISTING")

  if [[ "$url" == "$cur_url" && -n "$cur_hash" ]]; then
    hash="$cur_hash"
  else
    echo "  -> hashing ${pkg} ${ver} (${nix_sys})..." >&2
    hex=$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 "${url}.sha256" 2>/dev/null | awk '{print $1}' | grep -E '^[0-9a-fA-F]{64}$' || true)
    if [[ -n "$hex" ]]; then
      hash=$(nix-hash --to-sri --type sha256 "$hex")
    else
      hash=$(nix-hash --to-sri --type sha256 "$(nix-prefetch-url --type sha256 "$url")")
    fi
  fi

  jq -nc --arg version "$ver" --arg url "$url" --arg hash "$hash" \
    '{ version: $version, url: $url, hash: $hash }'
}

build_variant() {
  local pkg="$1" prefix="$2"
  local x64 arm
  x64=$(resolve_entry "$pkg" "$prefix" "x86_64-linux" "amd64")
  arm=$(resolve_entry "$pkg" "$prefix" "aarch64-linux" "arm64")
  [[ -n "$x64" && -n "$arm" ]] || { echo "[fail] missing assets for $pkg" >&2; exit 1; }
  jq -nc --argjson x64 "$x64" --argjson arm "$arm" \
    '{ "x86_64-linux": $x64, "aarch64-linux": $arm }'
}

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

jq -n \
  --argjson b "$(build_variant brave brave-browser_)" \
  --argjson bb "$(build_variant brave-beta brave-browser-beta_)" \
  --argjson o "$(build_variant brave-origin brave-origin_)" \
  --argjson ob "$(build_variant brave-origin-beta brave-origin-beta_)" \
  '{ brave: $b, "brave-beta": $bb, "brave-origin": $o, "brave-origin-beta": $ob }' > "$tmp"

jq -e 'keys | length == 4' "$tmp" >/dev/null
mv "$tmp" versions.json
echo "[+] Brave versions updated successfully."
