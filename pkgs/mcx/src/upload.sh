# shellcheck shell=bash
# Optional post-backup upload providers for mcx

_mcx_secret() {
  local val="${!1:-}" file="${XDG_CONFIG_HOME:-$HOME/.config}/mcx/secrets/$2"
  [[ -n "$val" ]] && {
    printf '%s\n' "$val"
    return 0
  }
  [[ -r "$file" ]] && {
    tr -d '\r\n' <"$file"
    return 0
  }
  return 1
}

mcx_cmd_upload() {
  local file="${1:-}" provider="${2:-}" bak_dir
  bak_dir="$(mcx_cfg_path '.backup_dir')"
  [[ -n "$file" && ! -f "$file" && -f "$bak_dir/$file" ]] && file="$bak_dir/$file"
  [[ -r "$file" ]] || {
    ui_err "Archive not readable: ${file:-<none>}"
    return 1
  }

  if [[ -z "$provider" ]]; then
    provider="$(mcx_cfg '.upload.provider')"
    provider="${provider:-pixeldrain}"
    if [[ -t 0 ]]; then
      printf '%s[ upload providers ]%s\n  1) pixeldrain\n  2) gofile\n  3) temp.sh\n  4) rclone (%s)\n' \
        "${CYAN}${BOLD}" "$NC" "$(mcx_cfg '.upload.rclone_remote')"
      local c
      printf '%s[➜] provider [1]:%s ' "${BLUE}${BOLD}" "$NC"
      IFS= read -r c || return 1
      case "${c:-1}" in
        1 | pixeldrain) provider="pixeldrain" ;;
        2 | gofile) provider="gofile" ;;
        3 | temp.sh) provider="temp.sh" ;;
        4 | rclone) provider="rclone" ;;
        *)
          ui_err "Invalid provider"
          return 1
          ;;
      esac
    fi
  fi

  local key resp url srv
  ui_info "Uploading $(basename "$file") to $provider..."
  case "$provider" in
    pixeldrain)
      key="$(_mcx_secret MCX_PIXELDRAIN_KEY pixeldrain.key || true)"
      if [[ -n "$key" ]]; then
        resp="$(printf 'user = ":%s"\n' "$key" | curl -#fSL -K - --upload-file "$file" "https://pixeldrain.com/api/file/$(basename "$file")")"
      else
        resp="$(curl -#fSL --upload-file "$file" "https://pixeldrain.com/api/file/$(basename "$file")")"
      fi
      url="https://pixeldrain.com/u/$(jq -r '.id // empty' <<<"$resp")"
      [[ "$url" != "https://pixeldrain.com/u/" ]] || {
        ui_err "Upload failed: $resp"
        return 1
      }
      ui_ok "Uploaded: $url"
      ;;
    gofile)
      srv="$(curl -sfSL "https://api.gofile.io/servers" | jq -r '.data.servers[0].name // empty')"
      [[ -n "$srv" ]] || {
        ui_err "Gofile server query failed"
        return 1
      }
      key="$(_mcx_secret MCX_GOFILE_TOKEN gofile.token || true)"
      if [[ -n "$key" ]]; then
        resp="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl -#fSL -K - -F "file=@$file" "https://${srv}.gofile.io/contents/uploadfile")"
      else
        resp="$(curl -#fSL -F "file=@$file" "https://${srv}.gofile.io/contents/uploadfile")"
      fi
      url="$(jq -r '.data.downloadPage // empty' <<<"$resp")"
      [[ -n "$url" ]] || {
        ui_err "Upload failed: $resp"
        return 1
      }
      ui_ok "Uploaded: $url"
      ;;
    temp.sh | tempsh)
      url="$(curl -#fSL -F "file=@$file" "https://temp.sh/upload")"
      ui_ok "Uploaded (3d expiry): $url"
      ;;
    rclone)
      command -v rclone >/dev/null 2>&1 || {
        ui_err "rclone not installed on PATH"
        return 1
      }
      local remote
      remote="$(mcx_cfg '.upload.rclone_remote')"
      rclone copy --progress "$file" "$remote"
      ui_ok "Uploaded via rclone -> $remote/$(basename "$file")"
      ;;
    *)
      ui_err "Unknown provider: $provider"
      return 1
      ;;
  esac
}
