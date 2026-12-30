# shellcheck shell=bash
# Verified archive restore with pre-restore snapshot and Nix symlink safety

mcx_cmd_restore() {
  local arc="${1:-}" target="${2:-}" bak_dir
  bak_dir="$(mcx_cfg_path '.backup_dir')"

  if [[ -z "$arc" ]]; then
    [[ -d "$bak_dir" && -t 0 ]] || {
      ui_err "Specify backup archive path/name"
      return 1
    }
    local list=() f i
    while IFS= read -r f; do list+=("$f"); done < <(find "$bak_dir" -maxdepth 1 -type f -name '*.tar.zst' | sort -r)
    ((${#list[@]} > 0)) || {
      ui_err "No archives found in $bak_dir"
      return 1
    }
    for i in "${!list[@]}"; do printf '  %s%d%s) %s\n' "$YELLOW" $((i + 1)) "$NC" "$(basename "${list[$i]}")"; done
    local c
    printf '%s[➜] select archive:%s ' "${BLUE}${BOLD}" "$NC"
    IFS= read -r c || return 1
    [[ "$c" =~ ^[0-9]+$ ]] && ((c >= 1 && c <= ${#list[@]})) || {
      ui_err "Invalid archive"
      return 1
    }
    arc="${list[$((c - 1))]}"
  elif [[ ! -f "$arc" && -f "$bak_dir/$arc" ]]; then
    arc="$bak_dir/$arc"
  fi
  [[ -r "$arc" ]] || {
    ui_err "Archive unreadable: $arc"
    return 1
  }

  if [[ -f "${arc}.sha256" ]]; then
    (cd "$(dirname "$arc")" && sha256sum -c "$(basename "${arc}.sha256")" >/dev/null 2>&1) || {
      ui_err "SHA-256 checksum mismatch: $arc"
      return 1
    }
  fi
  zstd -t "$arc" >/dev/null 2>&1 || {
    ui_err "zstd verify failed: $arc"
    return 1
  }
  ui_ok "Verified archive integrity"

  mcx_discover
  local dest="" key="" mode="SERVER" i
  if [[ -n "$target" && -d "$target" ]]; then
    dest="$(readlink -f "$target")"
    key="$(basename "$dest")"
  else
    [[ -z "$target" ]] && target="$(basename "$arc" | sed -E 's/_(server|saves|configs|xaero|pre-restore)_[0-9-]+.*$//')"
    for i in "${!TARGET_NAMES[@]}"; do
      if [[ "${TARGET_KEYS[$i]}" == "$target" || "$(_sanitize "${TARGET_KEYS[$i]}")" == "$target" ]]; then
        dest="${TARGET_PATHS[$i]}"
        key="${TARGET_KEYS[$i]}"
        mode="${TARGET_MODES[$i]}"
        break
      fi
    done
  fi
  [[ -n "$dest" ]] || {
    ui_err "Could not resolve restore target '$target' (pass --target <dir>)"
    return 1
  }

  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ui_info "[dry-run] restore $(basename "$arc") -> $dest ($mode)"
    return 0
  fi

  ui_confirm "Restore $(basename "$arc") into $dest?" "N" || return 0
  mcx_lock "$(_sanitize "$key")"
  [[ "$mode" == "SERVER" ]] && mcx_pause_unit "$dest" "stop"

  if [[ -d "$dest" ]] && [[ -n "$(ls -A "$dest" 2>/dev/null)" ]]; then
    mkdir -p "$bak_dir"
    local snap
    snap="$(_unique_dest "$bak_dir" "$(_sanitize "$key")" "pre-restore_$(date +'%Y-%m-%d_%H-%M-%S')")"
    tar -C "$dest" --exclude=./mods --exclude=./logs --warning=no-file-changed -cf - . | zstd -T0 -3 -q -o "$snap"
    ui_ok "Pre-restore snapshot: $snap"
  fi

  mkdir -p "$dest"
  local opts=(--overwrite)
  [[ "$mode" == "SERVER" ]] && opts+=(--exclude=./mods --exclude=mods --exclude=./eula.txt --exclude=eula.txt)
  zstd -dc "$arc" | tar "${opts[@]}" -xf - -C "$dest"
  ui_ok "Restored into $dest"

  [[ "$mode" == "SERVER" ]] && mcx_resume_unit
  mcx_unlock
}
