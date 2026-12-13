#!/usr/bin/env bash
# Shared fail-loud helpers for pkgs/*/update.sh scripts.
set -euo pipefail

die() {
  printf '[error] %s\n' "$*" >&2
  exit 1
}

log_info() {
  printf '[*] %s\n' "$*" >&2
}

log_ok() {
  printf '[+] %s\n' "$*" >&2
}

require_cmds() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "missing required command: $cmd"
  done
}

require_nonempty() {
  local label="$1" value="$2"
  [[ -n "$value" && "$value" != "null" ]] || die "empty or null value for: $label"
}

validate_sri() {
  local label="$1" hash="$2"
  [[ "$hash" =~ ^sha256-[A-Za-z0-9+/]{43}=$ ]] || die "invalid SRI sha256 for ${label}: ${hash}"
}

curl_strict() {
  local url="$1"
  shift

  local err_file body err_msg detail=""
  err_file=$(mktemp)
  if ! body=$(curl -fsSL --fail-with-body --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 60 "$@" "$url" 2>"$err_file"); then
    err_msg=$(cat "$err_file" 2>/dev/null || true)
    rm -f "$err_file"
    if [[ -n "$body" ]]; then
      detail=$(jq -r '.message // empty' <<< "$body" 2>/dev/null || printf '%s' "${body:0:180}")
    fi
    die "HTTP request failed for ${url}: ${err_msg}${detail:+ (${detail})}"
  fi
  rm -f "$err_file"
  printf '%s' "$body"
}

gh_api() {
  local endpoint="$1"
  local url="$endpoint"
  [[ "$url" == http://* || "$url" == https://* ]] || url="https://api.github.com/${endpoint#/}"

  local token="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
  local headers=(-H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
  if [[ -n "$token" ]]; then
    headers+=(-H "Authorization: Bearer ${token}")
  fi

  curl_strict "$url" "${headers[@]}"
}

sha256_hex_to_sri() {
  local label="$1" hex="$2"
  [[ "$hex" =~ ^[0-9a-fA-F]{64}$ ]] || die "invalid sha256 hex for ${label}: ${hex}"
  local sri
  sri=$(nix-hash --to-sri --type sha256 "$hex")
  validate_sri "$label" "$sri"
  printf '%s\n' "$sri"
}

prefetch_sri() {
  local label="$1" url="$2" mode="${3:-flat}"
  local args=(--extra-experimental-features nix-command --json)
  [[ "$mode" == "unpack" ]] && args+=(--unpack)

  local out hash
  out=$(nix store prefetch-file "${args[@]}" "$url") || die "nix store prefetch-file failed for ${label}: ${url}"
  hash=$(jq -er '.hash' <<< "$out") || die "missing .hash in prefetch output for ${label}"
  validate_sri "$label" "$hash"
  printf '%s\n' "$hash"
}

atomic_write_json() {
  local target="$1" invariant="${2:-.}"
  local tmp
  tmp=$(mktemp "${target}.XXXXXX")
  if ! jq . > "$tmp"; then
    rm -f "$tmp"
    die "invalid JSON input for ${target}"
  fi
  if ! jq -e "$invariant" "$tmp" >/dev/null; then
    rm -f "$tmp"
    die "JSON invariant check failed (${invariant}) for ${target}"
  fi
  mv "$tmp" "$target"
}

json_diff_summary() {
  local pkg_label="$1" old_json="$2" new_file="$3"
  jq -rn --arg pkg "$pkg_label" --argjson old "$old_json" --slurpfile new "$new_file" '
    def norm(obj):
      if obj | type != "object" then {}
      elif obj | has("version") then { ($pkg): obj.version }
      else
        obj | to_entries | map(
          if (.value | type == "object") and (.value | has("version")) then
            { key: .key, value: .value.version }
          elif (.value | type == "object") then
            {
              key: .key,
              value: (
                .value | to_entries | map("\(.key)=\(.value.version // "?")") | sort | join(",")
              )
            }
          else empty
          end
        ) | from_entries
      end;

    def collapse(s):
      (s | split(",") | map(split("=")[1] // .) | unique) as $vers |
      if ($vers | length) == 1 then $vers[0] else s end;

    (norm($old)) as $o | (norm($new[0])) as $n |
    ($n | keys_unsorted)[] as $k |
    (($o[$k] // "<none>") | collapse(.)) as $ov |
    (($n[$k] // "") | collapse(.)) as $nv |
    if $ov != $nv then "\($k): \($ov) -> \($nv)" else empty end
  '
}
