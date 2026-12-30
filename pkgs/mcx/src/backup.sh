# shellcheck shell=bash
# Locking, systemd pause/resume, zstd-verified archive creation, list, and prune

_MCX_LOCK_ACTIVE=0
_MCX_STOPPED_SCOPE=""
_MCX_STOPPED_UNIT=""
_LAST_ARCHIVES=()

mcx_lock() {
  local dir="${XDG_STATE_HOME:-$HOME/.local/state}/mcx/locks"
  local file="$dir/${1//[^a-zA-Z0-9._-]/_}.lock"
  mkdir -p "$dir"
  exec 9>"$file"
  flock -n 9 || {
    ui_err "Lock held by another mcx run: $file"
    return 1
  }
  _MCX_LOCK_ACTIVE=1
}

mcx_unlock() {
  if [[ "$_MCX_LOCK_ACTIVE" -eq 1 ]]; then
    flock -u 9 2>/dev/null || true
    exec 9>&- 2>/dev/null || true
    _MCX_LOCK_ACTIVE=0
  fi
}

_mcx_find_unit() {
  local target_real scope sctl unit wd
  [[ "${MCX_NO_SYSTEMD:-0}" -eq 1 ]] && return 1
  command -v systemctl >/dev/null 2>&1 || return 1
  target_real="$(readlink -f "$1")"
  for scope in user system; do
    sctl=(systemctl)
    [[ "$scope" == "user" ]] && sctl+=(--user)
    while IFS= read -r unit; do
      [[ -z "$unit" ]] && continue
      wd="$("${sctl[@]}" show "$unit" -p WorkingDirectory --value 2>/dev/null || true)"
      [[ -n "$wd" && "$(readlink -f "$wd" 2>/dev/null || true)" == "$target_real" ]] && {
        printf '%s\t%s\n' "$scope" "$unit"
        return 0
      }
    done < <("${sctl[@]}" list-units --type=service --state=running --plain --no-legend 2>/dev/null | awk '{print $1}')
  done
  return 1
}

mcx_pause_unit() {
  local path="$1" policy="${2:-ask}" info
  info="$(_mcx_find_unit "$path" || true)"
  [[ -n "$info" ]] || return 0
  local scope="${info%%	*}" unit="${info#*	}"
  [[ "$policy" == "live" ]] && {
    ui_warn "Live hot backup while $scope:$unit runs"
    return 0
  }
  if [[ "$policy" == "ask" ]] && ! ui_confirm "Stop $scope:$unit atomically during operation?" "Y"; then
    ui_warn "Proceeding live without stopping $unit"
    return 0
  fi
  ui_info "Stopping $scope service $unit..."
  if [[ "$scope" == "user" ]]; then
    systemctl --user stop "$unit"
  elif [[ "$EUID" -eq 0 ]]; then
    systemctl stop "$unit"
  else
    sudo systemctl stop "$unit"
  fi
  _MCX_STOPPED_SCOPE="$scope"
  _MCX_STOPPED_UNIT="$unit"
}

mcx_resume_unit() {
  [[ -n "$_MCX_STOPPED_UNIT" ]] || return 0
  local scope="$_MCX_STOPPED_SCOPE" unit="$_MCX_STOPPED_UNIT"
  _MCX_STOPPED_SCOPE=""
  _MCX_STOPPED_UNIT=""
  ui_info "Restarting $scope service $unit..."
  if [[ "$scope" == "user" ]]; then
    systemctl --user start "$unit"
  elif [[ "$EUID" -eq 0 ]]; then
    systemctl start "$unit"
  else
    sudo systemctl start "$unit"
  fi
}

_sanitize() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-//; s/-$//'; }

_unique_dest() {
  local dir="$1" stem="$2" date_tag="$3" candidate="$1/${2}_${3}.tar.zst" n=1
  while [[ -e "$candidate" ]]; do
    n=$((n + 1))
    candidate="$dir/${stem}_${date_tag}-${n}.tar.zst"
  done
  printf '%s\n' "$candidate"
}

_tar_plan() {
  local src="$1" mode="$2" pat xd p
  _PLAN_EXCLUDES=()
  _PLAN_INCLUDES=()
  case "$mode" in
    SAVES) [[ -d "$src/saves" ]] && _PLAN_INCLUDES=("saves") ;;
    CONFIGS)
      _PLAN_EXCLUDES=("--exclude=sessions" "--exclude=crash_assistant" "--exclude=*.xwmc" "--exclude=*.outdated")
      shopt -s nullglob
      for p in "$src"/config "$src"/options*.txt "$src"/servers.dat "$src"/*profiles*.json "$src"/usercache.json; do
        [[ -e "$p" ]] && _PLAN_INCLUDES+=("$(basename "$p")")
      done
      shopt -u nullglob
      ;;
    XAERO)
      while IFS= read -r xd; do [[ -d "$src/$xd" ]] && _PLAN_INCLUDES+=("$xd"); done < <(mcx_cfg_list '.xaero_dirs')
      [[ -f "$src/servers.dat" ]] && _PLAN_INCLUDES+=("servers.dat")
      ;;
    SERVER)
      _PLAN_INCLUDES=(".")
      while IFS= read -r pat; do _PLAN_EXCLUDES+=("--exclude=$pat"); done < <(mcx_cfg_list '.server_excludes')
      ;;
  esac
  ((${#_PLAN_INCLUDES[@]} > 0))
}

_run_backup_item() {
  local name="$1" src="$2" mode="$3" key="$4" lifecycle="$5"
  local bak_dir level date_tag safe dest tmp prog err rc=0
  bak_dir="$(mcx_cfg_path '.backup_dir')"
  level="$(mcx_cfg '.zstd_level')"
  level="${level:-10}"

  _tar_plan "$src" "$mode" || {
    ui_warn "No data for $name ($mode); skipping"
    return 0
  }
  safe="$(_sanitize "${key}_${mode}")"
  date_tag="$(date +'%Y-%m-%d_%H-%M-%S')"
  dest="$(_unique_dest "$bak_dir" "$safe" "$date_tag")"

  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ui_info "[dry-run] $name -> $dest (includes: ${_PLAN_INCLUDES[*]})"
    return 0
  fi

  mkdir -p "$bak_dir"
  mcx_lock "$safe"
  [[ "$mode" == "SERVER" ]] && mcx_pause_unit "$src" "$lifecycle"

  tmp="${dest}.part"
  prog="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/mcx-prog.XXXXXX")"
  err="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/mcx-err.XXXXXX")"
  _MCX_CLEANUP_FILES+=("$prog" "$err" "$tmp")

  (
    set -o pipefail
    local bytes pv_opt=(-n)
    bytes="$(cd "$src" && du -sb -c -- "${_PLAN_INCLUDES[@]}" 2>/dev/null | awk 'END{print $1+0}' || echo 0)"
    [[ "$bytes" =~ ^[0-9]+$ && "$bytes" -gt 0 ]] && pv_opt+=(-s "$bytes")
    tar -C "$src" -cf - "${_PLAN_EXCLUDES[@]}" --warning=no-file-changed -- "${_PLAN_INCLUDES[@]}" 2>"$err" \
      | pv "${pv_opt[@]}" 2>"$prog" \
      | zstd -T0 "-$level" -q -o "$tmp"
  ) &
  local pid=$!
  ui_progress "$pid" "compressing $name..." "$prog"
  wait "$pid" || rc=$?
  [[ "$mode" == "SERVER" ]] && mcx_resume_unit

  if ((rc > 1)) || [[ ! -s "$tmp" ]] || ! zstd -t "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    mcx_unlock
    ui_err "Backup failed or failed zstd verify for $name (rc=$rc)"
    [[ -s "$err" ]] && sed 's/^/  /' "$err" >&2
    return 1
  fi
  mv -f "$tmp" "$dest"
  (cd "$(dirname "$dest")" && sha256sum "$(basename "$dest")" >"${dest}.sha256")
  mcx_unlock
  ((rc == 1)) && ui_warn "Files changed mid-read for $name"
  ui_ok "Saved: $dest ($(du -sh "$dest" | awk '{print $1}'))"
  _LAST_ARCHIVES+=("$dest")
}

mcx_cmd_backup() {
  local query="${1:-}" mode_filter="${2:-}" lifecycle="${3:-ask}" upload="${4:-ask}" prune="${5:-0}"
  mcx_discover
  ((${#TARGET_NAMES[@]} > 0)) || {
    ui_err "No targets found"
    return 1
  }

  local idx=() i
  if [[ -n "$query" ]]; then
    for i in "${!TARGET_NAMES[@]}"; do
      if [[ "${TARGET_KEYS[$i]}" == "$query" || "${TARGET_PATHS[$i]}" == "$query" || "${TARGET_NAMES[$i]}" == "$query" ]]; then
        [[ -z "$mode_filter" || "${TARGET_MODES[$i]}" == "${mode_filter^^}" ]] && idx+=("$i")
      fi
    done
    ((${#idx[@]} > 0)) || {
      ui_err "No matching target for '$query'"
      return 1
    }
  elif [[ "${MCX_ALL:-0}" -eq 1 ]]; then
    for i in "${!TARGET_NAMES[@]}"; do
      [[ -z "$mode_filter" || "${TARGET_MODES[$i]}" == "${mode_filter^^}" ]] && idx+=("$i")
    done
    ((${#idx[@]} > 0)) || {
      ui_err "No matching target for mode '$mode_filter'"
      return 1
    }
  else
    [[ -t 0 ]] || {
      ui_err "Pass target name or --all when running non-interactively"
      return 1
    }
    printf '%s[ backup targets ]%s\n' "${CYAN}${BOLD}" "$NC"
    for i in "${!TARGET_NAMES[@]}"; do
      printf '  %s%d%s) %s\n' "$YELLOW" $((i + 1)) "$NC" "${TARGET_NAMES[$i]}"
    done
    printf '  %s%d%s) all of the above\n\n' "$YELLOW" $((${#TARGET_NAMES[@]} + 1)) "$NC"
    local choice
    printf '%s[➜] select option:%s ' "${BLUE}${BOLD}" "$NC"
    IFS= read -r choice || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]]; then
      if ((choice == ${#TARGET_NAMES[@]} + 1)); then
        idx=("${!TARGET_NAMES[@]}")
      elif ((choice >= 1 && choice <= ${#TARGET_NAMES[@]})); then
        idx=($((choice - 1)))
      fi
    fi
    ((${#idx[@]} > 0)) || {
      ui_err "Invalid selection"
      return 1
    }
  fi

  _LAST_ARCHIVES=()
  for i in "${idx[@]}"; do
    _run_backup_item "${TARGET_NAMES[$i]}" "${TARGET_PATHS[$i]}" "${TARGET_MODES[$i]}" "${TARGET_KEYS[$i]}" "$lifecycle"
  done

  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0
  ((prune == 1)) && mcx_cmd_prune "" "$(mcx_cfg '.keep')"

  ((${#_LAST_ARCHIVES[@]} > 0)) || return 0
  if [[ "$upload" != "none" ]]; then
    local f
    if [[ "$upload" != "ask" ]]; then
      for f in "${_LAST_ARCHIVES[@]}"; do mcx_cmd_upload "$f" "$upload"; done
    elif [[ -t 0 && -t 1 && "${MCX_QUIET:-0}" -eq 0 ]] && ui_confirm "Upload backup archive(s) now?" "N"; then
      for f in "${_LAST_ARCHIVES[@]}"; do mcx_cmd_upload "$f" ""; done
    fi
  fi
}

mcx_cmd_list() {
  local bak_dir f
  bak_dir="$(mcx_cfg_path '.backup_dir')"
  [[ -d "$bak_dir" ]] || {
    ui_info "No backup dir yet: $bak_dir"
    return 0
  }
  while IFS= read -r f; do
    [[ -z "${1:-}" || "$(basename "$f")" == *"$1"* ]] && printf '  %-50s %6s\n' "$(basename "$f")" "$(du -sh "$f" | awk '{print $1}')"
  done < <(find "$bak_dir" -maxdepth 1 -type f -name '*.tar.zst' | sort -r)
}

mcx_cmd_prune() {
  local prefix="${1:-}" keep="${2:-10}" bak_dir f files=()
  bak_dir="$(mcx_cfg_path '.backup_dir')"
  [[ -d "$bak_dir" && "$keep" =~ ^[0-9]+$ && "$keep" -ge 1 ]] || return 0
  while IFS= read -r f; do files+=("$f"); done < <(find "$bak_dir" -maxdepth 1 -type f -name "${prefix}*.tar.zst" | sort -r)
  ((${#files[@]} <= keep)) && {
    ui_info "Keeping all ${#files[@]} matching archive(s)"
    return 0
  }
  local rm_list=("${files[@]:$keep}")
  ui_confirm "Delete ${#rm_list[@]} old archive(s) older than newest $keep?" "N" || return 0
  for f in "${rm_list[@]}"; do rm -f -- "$f" "${f}.sha256"; done
  ui_ok "Pruned ${#rm_list[@]} old archive(s)"
}
