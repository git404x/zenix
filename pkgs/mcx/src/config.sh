# shellcheck shell=bash
# Layered XDG JSON config loader for mcx

MCX_CFG=""

mcx_expand() {
  local p="$1"
  local data="${XDG_DATA_HOME:-$HOME/.local/share}"
  local conf="${XDG_CONFIG_HOME:-$HOME/.config}"
  local state="${XDG_STATE_HOME:-$HOME/.local/state}"
  p="${p//\$XDG_DATA_HOME/$data}"
  p="${p//\$XDG_CONFIG_HOME/$conf}"
  p="${p//\$XDG_STATE_HOME/$state}"
  p="${p//\$HOME/$HOME}"
  local tilde='~'
  case "$p" in
    "$tilde"/*) p="$HOME/${p#"$tilde"/}" ;;
    "$tilde") p="$HOME" ;;
  esac
  printf '%s\n' "$p" 2>/dev/null || return 0
}

mcx_load_config() {
  local lib_dir="${MCX_LIB_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
  local base="${MCX_DEFAULT_CONFIG:-$lib_dir/../config.json}"
  local user="${XDG_CONFIG_HOME:-$HOME/.config}/mcx/config.json"
  local files=("$base") f

  for f in "/etc/mcx/config.json" "$user" "${MCX_CONFIG:-}"; do
    [[ -n "$f" && -r "$f" ]] || continue
    jq empty "$f" >/dev/null 2>&1 || {
      ui_err "Invalid JSON: $f"
      return 1
    }
    files+=("$f")
  done

  MCX_CFG="$(jq -s --arg sys "${MC_SYSTEM_DIR:-}" '
    reduce .[] as $item ({}; . * $item)
    | .server_roots = (((.server_roots // []) + (.extra_server_roots // []) + (if $sys != "" then [$sys] else [] end)) | unique)
    | .client_roots = (((.client_roots // []) + (.extra_client_roots // [])) | unique)
    | .xaero_dirs = (((.xaero_dirs // []) + (.extra_xaero_dirs // [])) | unique)
  ' "${files[@]}")"
}

mcx_cfg() { jq -r "$1 // empty" <<<"$MCX_CFG"; }
mcx_cfg_path() { mcx_expand "$(mcx_cfg "$1")"; }
mcx_cfg_list() {
  local item
  while IFS= read -r item; do
    [[ -n "$item" ]] && mcx_expand "$item"
  done < <(jq -r "$1 // [] | .[]" <<<"$MCX_CFG")
}
