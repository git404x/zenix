#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -t 1 || -n "${GITHUB_ACTIONS:-}" ]]; then
  C_RED='\033[1;31m' C_GRN='\033[1;32m' C_YLW='\033[1;33m'
  C_BLU='\033[1;34m' C_CYN='\033[1;36m' C_RST='\033[0m'
else
  C_RED='' C_GRN='' C_YLW='' C_BLU='' C_CYN='' C_RST=''
fi

log_info() { echo -e "${C_CYN}==>${C_RST} ${C_BLU}$*${C_RST}"; }
log_ok()   { echo -e "${C_GRN}[ok]${C_RST} $*"; }
log_warn() { echo -e "${C_YLW}[skip]${C_RST} $*"; }
log_err()  { echo -e "${C_RED}[fail]${C_RST} $*" >&2; }

gh_out() {
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT" || true
}

run_logged() {
  local log_name="$1"
  shift
  mkdir -p "$REPO_ROOT/logs"
  local rc=0
  "$@" 2>&1 | tee "$REPO_ROOT/logs/$log_name" || rc=${PIPESTATUS[0]}
  return "$rc"
}

cmd_discover_builds() {
  cd "$REPO_ROOT"
  log_info "discovering flake build targets..."
  local raw targets_json has_targets
  raw=$(nix eval --json --impure --file "$REPO_ROOT/.github/ci.nix")
  targets_json=$(jq -ce '{ include: (sort_by(.name) | unique_by(.drv) | map(del(.drv))) }' <<< "$raw")
  has_targets=$(jq -r 'if (.include | length) > 0 then "true" else "false" end' <<< "$targets_json")

  jq -r '.include[] | "  - \(.name) [\(.runner)]"' <<< "$targets_json"
  log_ok "discovered $(jq '.include | length' <<< "$targets_json") build target(s)"

  gh_out "targets" "$targets_json"
  gh_out "has_targets" "$has_targets"
}

cmd_build() {
  local name="$1" target="$2"
  cd "$REPO_ROOT"
  log_info "[build] $name -> .#$target"

  local safe_log rc=0
  safe_log=$(tr ' /()' '____' <<< "$name")
  run_logged "build-${safe_log}.log" nix build ".#${target}" -L || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    log_err "[build] $name failed (exit $rc)"
    [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::error title=build/${name} failed::exit $rc"
    exit "$rc"
  fi
  log_ok "[build] $name passed"
}

cmd_update() {
  local filter="${1:-all}"
  cd "$REPO_ROOT"

  local scripts=() script pkg
  if [[ "$filter" == "all" || -z "$filter" ]]; then
    while IFS= read -r script; do
      scripts+=("$script")
    done < <(find "$REPO_ROOT/pkgs" -mindepth 2 -maxdepth 2 -name "update.sh" | sort)
  else
    script="$REPO_ROOT/pkgs/$filter/update.sh"
    [[ -f "$script" ]] || { log_err "no updater found at pkgs/$filter/update.sh"; exit 1; }
    scripts+=("$script")
  fi

  [[ ${#scripts[@]} -gt 0 ]] || { log_warn "no pkg updaters found"; return 0; }

  for script in "${scripts[@]}"; do
    pkg=$(basename "$(dirname "$script")")
    log_info "updating pkg: $pkg"
    bash "$script"
  done

  if git diff --quiet -- 'pkgs/*/versions.json' 'pkgs/*/sources.json'; then
    log_ok "all packages already up-to-date"
    gh_out "updated" "false"
  else
    log_ok "package manifests updated:"
    git status -s -- 'pkgs/*/versions.json' 'pkgs/*/sources.json'
    gh_out "updated" "true"
  fi
}

cmd_commit() {
  cd "$REPO_ROOT"
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  git add pkgs/*/versions.json pkgs/*/sources.json
  if git diff --cached --quiet; then
    log_ok "no staged updates to commit"
    gh_out "sha" ""
    return 0
  fi
  git commit -m "chore(pkgs): update package versions"
  git pull --rebase --autostash origin main
  git push origin HEAD:main
  local sha
  sha=$(git rev-parse HEAD)
  log_ok "pushed commit $sha"
  gh_out "sha" "$sha"
}

cmd_lint() {
  cd "$REPO_ROOT"
  log_info "running static checks (nixpkgs-fmt, shellcheck, actionlint, flake check)..."
  nixpkgs-fmt --check flake.nix lib/ overlays/ modules/ pkgs/ .github/ci.nix
  find .github pkgs -type f -name '*.sh' -exec shellcheck -x -s bash {} +
  actionlint -color .github/workflows/*.yml
  nix flake check --no-build --all-systems
  log_ok "all static and flake checks passed"
}

usage() {
  cat <<'EOF'
usage: ci.sh <command> [args...]

commands:
  discover-builds              auto-detect all packages across flake systems
  build <name> <target>        build a single flake package target
  update [pkg|all]             run discovered pkgs/*/update.sh updaters
  commit                       commit and push updated package manifests
  lint                         run nixpkgs-fmt, shellcheck, actionlint, flake check
EOF
}

case "${1:-}" in
discover-builds)
  cmd_discover_builds
  ;;
build)
  [[ $# -eq 3 ]] || { usage >&2; exit 1; }
  cmd_build "$2" "$3"
  ;;
update)
  cmd_update "${2:-all}"
  ;;
commit)
  cmd_commit
  ;;
lint)
  cmd_lint
  ;;
-h | --help)
  usage
  ;;
*)
  log_err "unknown command: ${1:-<none>}"
  usage >&2
  exit 1
  ;;
esac
