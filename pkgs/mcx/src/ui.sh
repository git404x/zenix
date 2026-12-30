# shellcheck shell=bash
# Terminal UI helpers and progress bar for mcx

_MCX_CURSOR_HIDDEN=0

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  RED=$'\033[1;31m'
  GREEN=$'\033[1;32m'
  YELLOW=$'\033[1;33m'
  BLUE=$'\033[1;34m'
  CYAN=$'\033[1;36m'
  BOLD=$'\033[1m'
  NC=$'\033[0m'
else
  RED=""
  GREEN=""
  YELLOW=""
  BLUE=""
  CYAN=""
  BOLD=""
  NC=""
fi

ui_ok() { [[ "${MCX_QUIET:-0}" -eq 0 ]] && printf '%s[✔]%s %s\n' "${GREEN}${BOLD}" "$NC" "$*"; return 0; }
ui_info() { [[ "${MCX_QUIET:-0}" -eq 0 ]] && printf '%s[•]%s %s\n' "${CYAN}${BOLD}" "$NC" "$*"; return 0; }
ui_warn() { printf '%s[⚠]%s %s\n' "${YELLOW}${BOLD}" "$NC" "$*" >&2; }
ui_err() { printf '%s[✖]%s %s\n' "${RED}${BOLD}" "$NC" "$*" >&2; }

ui_show_cursor() {
  if [[ "$_MCX_CURSOR_HIDDEN" -eq 1 ]]; then
    tput cnorm 2>/dev/null || printf '\e[?25h'
    _MCX_CURSOR_HIDDEN=0
  fi
}

ui_confirm() {
  local prompt="$1" default="${2:-N}" reply="" hint="[y/N]"
  [[ "${MCX_YES:-0}" -eq 1 ]] && return 0
  [[ ! -t 0 ]] && [[ "${default^^}" == "Y" ]] && return 0
  [[ ! -t 0 ]] && return 1
  [[ "${default^^}" == "Y" ]] && hint="[Y/n]"
  printf '%s[?]%s %s %s ' "${BLUE}${BOLD}" "$NC" "$prompt" "$hint" >&2
  IFS= read -r reply || true
  reply="${reply:-$default}"
  [[ "${reply,,}" == "y" || "${reply,,}" == "yes" ]]
}

ui_progress() {
  local pid=$1 msg=$2 prog=$3
  local frames=("ᗧ · · · ·" " ᗧ · · · " "  ᗧ · ·  " "   ᗧ ·   " "    ᗧ    " "· · · · ᗤ" "· · · ᗤ  " "· · ᗤ    " "· ᗤ      ")
  [[ ! -t 1 || "${MCX_QUIET:-0}" -eq 1 ]] && return 0

  tput civis 2>/dev/null || true
  _MCX_CURSOR_HIDDEN=1
  while kill -0 "$pid" 2>/dev/null; do
    local f val pct cols max txt
    for f in "${frames[@]}"; do
      kill -0 "$pid" 2>/dev/null || break
      pct=""
      if [[ -s "$prog" ]]; then
        val=$(tail -n 1 "$prog" 2>/dev/null | tr -dc '0-9')
        [[ -n "$val" ]] && pct="[${val}%] "
      fi
      cols=$(tput cols 2>/dev/null || echo 80)
      max=$((cols - 18 - ${#pct}))
      txt="$msg"
      [[ ${#txt} -gt $max && $max -gt 3 ]] && txt="${txt:0:$((max - 3))}..."
      printf '\r\033[K%s[ %s ]%s %s%s%s%s' "${YELLOW}${BOLD}" "$f" "$NC" "$GREEN" "$pct" "$CYAN" "$txt${NC}"
      sleep 0.15
    done
  done
  printf '\r\033[K'
  ui_show_cursor
}
