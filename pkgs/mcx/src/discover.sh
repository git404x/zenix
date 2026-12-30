# shellcheck shell=bash
# Target auto-discovery for servers and clients (saves, configs, Xaero maps)

TARGET_NAMES=()
TARGET_PATHS=()
TARGET_MODES=()
TARGET_KEYS=()

_add_target() {
  [[ -d "$2" ]] || return 0
  TARGET_NAMES+=("$1")
  TARGET_PATHS+=("$2")
  TARGET_MODES+=("$3")
  TARGET_KEYS+=("$4")
}

_client_dir() {
  if [[ -d "$1/minecraft" ]]; then
    printf '%s\n' "$1/minecraft"
  elif [[ -d "$1/.minecraft" ]]; then
    printf '%s\n' "$1/.minecraft"
  else
    printf '%s\n' "$1"
  fi
}

_is_server() {
  [[ -f "$1/server.properties" || -f "$1/eula.txt" || -d "$1/world" ]]
}

_is_client() {
  local gdir xd
  gdir="$(_client_dir "$1")"
  [[ -f "$1/instance.cfg" || -f "$1/profile.json" || -d "$gdir/saves" || -f "$gdir/options.txt" ]] && return 0
  while IFS= read -r xd; do
    [[ -d "$gdir/$xd" ]] && return 0
  done < <(mcx_cfg_list '.xaero_dirs')
  return 1
}

mcx_discover() {
  TARGET_NAMES=()
  TARGET_PATHS=()
  TARGET_MODES=()
  TARGET_KEYS=()
  local bak_real root c resolved
  bak_real="$(readlink -f "$(mcx_cfg_path '.backup_dir')" 2>/dev/null || true)"
  declare -A seen=()

  while IFS= read -r root; do
    [[ -d "$root" ]] || continue
    for c in "$root" "$root"/*; do
      [[ -d "$c" ]] || continue
      resolved="$(readlink -f "$c")"
      [[ "$resolved" == "$bak_real" || -n "${seen[$resolved]:-}" ]] && continue
      if _is_server "$resolved"; then
        seen["$resolved"]=1
        local b
        b="$(basename "$c")"
        _add_target "$b (server)" "$resolved" "SERVER" "$b"
      fi
    done
  done < <(mcx_cfg_list '.server_roots')

  while IFS= read -r root; do
    [[ -d "$root" ]] || continue
    local candidates=("$root"/*)
    _is_client "$root" && candidates=("$root")
    for c in "${candidates[@]}"; do
      [[ -d "$c" ]] || continue
      resolved="$(readlink -f "$c")"
      [[ -n "${seen[$resolved]:-}" ]] && continue
      if _is_client "$resolved"; then
        seen["$resolved"]=1
        local gdir label xd
        gdir="$(_client_dir "$resolved")"
        label="$(basename "$c")"
        label="${label#.}"
        [[ -d "$gdir/saves" ]] && _add_target "$label (saves)" "$gdir" "SAVES" "$label"
        _add_target "$label (configs)" "$gdir" "CONFIGS" "$label"
        while IFS= read -r xd; do
          if [[ -d "$gdir/$xd" ]]; then
            _add_target "$label (xaero)" "$gdir" "XAERO" "$label"
            break
          fi
        done < <(mcx_cfg_list '.xaero_dirs')
      fi
    done
  done < <(mcx_cfg_list '.client_roots')
}
