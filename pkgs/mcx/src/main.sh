#!/usr/bin/env bash
set -euo pipefail

MCX_VERSION="${MCX_VERSION:-unknown version}"
MCX_LIB_DIR="${MCX_LIB_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
_MCX_CLEANUP_FILES=()
export DRY_RUN=0
export MCX_ALL=0

# shellcheck source=ui.sh
source "$MCX_LIB_DIR/ui.sh"
# shellcheck source=config.sh
source "$MCX_LIB_DIR/config.sh"
# shellcheck source=discover.sh
source "$MCX_LIB_DIR/discover.sh"
# shellcheck source=backup.sh
source "$MCX_LIB_DIR/backup.sh"
# shellcheck source=restore.sh
source "$MCX_LIB_DIR/restore.sh"
# shellcheck source=upload.sh
source "$MCX_LIB_DIR/upload.sh"
# shellcheck source=test.sh
source "$MCX_LIB_DIR/test.sh"

_cleanup() {
  ui_show_cursor
  ((${#_MCX_CLEANUP_FILES[@]} > 0)) && rm -f "${_MCX_CLEANUP_FILES[@]}" 2>/dev/null || true
  mcx_resume_unit 2>/dev/null || true
  mcx_unlock 2>/dev/null || true
}
trap _cleanup EXIT INT TERM

mcx_help() {
  cat <<'EOF'
Usage: mcx [backup|restore|upload|list|prune|discover|config] [options] [args]

Options:
  -a, --all                                 Select all discovered targets
  -m, --mode <SERVER|SAVES|CONFIGS|XAERO>   Filter backup mode
      --stop | --live                       Atomic systemd stop vs hot live backup
      --upload [provider] | --no-upload     Upload immediately or skip prompt
      --prune                               Prune old archives after backup
      --target <name|dir>                   Restore target directory
      --provider <name>                     pixeldrain | gofile | temp.sh | rclone
      --keep <N>                            Retention count for prune
  -n, --dry-run                             Simulate discovery/plan without disk writes
  -t, --test                                Run isolated /tmp self-test suite
  -y, --yes                                 Non-interactive confirmation
  -q, --quiet                               Suppress status output
  -v, --version                             Print version
  -h, --help                                Show help
EOF
}

main() {
  local cmd="${1:-backup}" args=() mode="" lifecycle="ask" upload="ask" prune=0 target="" provider="" keep="" run_tests=0
  case "$cmd" in
    -h | --help)
      mcx_help
      return 0
      ;;
    -v | --version)
      printf 'mcx %s\n' "$MCX_VERSION"
      return 0
      ;;
    -t | --test)
      run_tests=1
      shift
      ;;
    backup | restore | upload | list | prune | discover | config) shift ;;
    *) cmd="backup" ;;
  esac

  while (($# > 0)); do
    case "$1" in
      -h | --help)
        mcx_help
        return 0
        ;;
      -v | --version)
        printf 'mcx %s\n' "$MCX_VERSION"
        return 0
        ;;
      -a | --all)
        export MCX_ALL=1
        shift
        ;;
      -n | --dry-run)
        export DRY_RUN=1
        shift
        ;;
      -t | --test)
        run_tests=1
        shift
        ;;
      -m | --mode)
        mode="${2:?missing mode}"
        shift 2
        ;;
      --stop)
        lifecycle="stop"
        shift
        ;;
      --live)
        lifecycle="live"
        shift
        ;;
      --no-upload)
        upload="none"
        shift
        ;;
      --upload)
        if [[ -n "${2:-}" && "${2:-}" != -* ]]; then
          upload="$2"
          shift 2
        else
          upload="auto"
          shift
        fi
        ;;
      --prune)
        prune=1
        shift
        ;;
      --target)
        target="${2:?missing target}"
        shift 2
        ;;
      --provider)
        provider="${2:?missing provider}"
        shift 2
        ;;
      --keep)
        keep="${2:?missing keep}"
        shift 2
        ;;
      -y | --yes)
        export MCX_YES=1
        shift
        ;;
      -q | --quiet)
        export MCX_QUIET=1
        shift
        ;;
      -*)
        ui_err "Unknown option: $1"
        return 1
        ;;
      *)
        args+=("$1")
        shift
        ;;
    esac
  done

  if [[ "$run_tests" -eq 1 ]]; then
    mcx_run_self_tests
    return $?
  fi

  mcx_load_config
  [[ "$upload" == "auto" ]] && upload="$(mcx_cfg '.upload.provider')"

  case "$cmd" in
    backup) mcx_cmd_backup "${args[0]:-}" "$mode" "$lifecycle" "$upload" "$prune" ;;
    restore) mcx_cmd_restore "${args[0]:-}" "$target" ;;
    upload) mcx_cmd_upload "${args[0]:-}" "$provider" ;;
    list) mcx_cmd_list "${args[0]:-}" ;;
    prune) mcx_cmd_prune "${args[0]:-}" "${keep:-$(mcx_cfg '.keep')}" ;;
    discover)
      mcx_discover
      local i
      for i in "${!TARGET_NAMES[@]}"; do printf '  %-24s %-8s %s\n' "${TARGET_NAMES[$i]}" "${TARGET_MODES[$i]}" "${TARGET_PATHS[$i]}"; done
      ;;
    config) jq . <<<"$MCX_CFG" ;;
  esac
}

main "$@"
