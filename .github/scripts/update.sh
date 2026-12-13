#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT=$(git rev-parse --show-toplevel)
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../shared/update-lib.sh
source "${REPO_ROOT}/shared/update-lib.sh"

TARGET="${1:-all}"
DRY_RUN="${DRY_RUN:-false}"
CACHE_PATHS_FILE="${CACHE_PATHS_FILE:-}"
SUMMARY_FILE="${GITHUB_STEP_SUMMARY:-/dev/null}"

cd "$REPO_ROOT"
require_cmds git jq nix

pkg_targets() {
  CI_PKG="$1" nix eval --json --accept-flake-config --impure --file "${REPO_ROOT}/.github/ci.nix" |
    jq -r '.[]'
}

rollback_pkg() {
  local pkg="$1"
  git checkout -- "pkgs/${pkg}"
  git clean -fd "pkgs/${pkg}" >/dev/null
}

append_summary() {
  {
    printf '%s\n' "$@"
  } >> "$SUMMARY_FILE"
}

compute_pkg_diff() {
  local pkg="$1" file old_json
  for file in versions.json sources.json; do
    if [[ -f "pkgs/${pkg}/${file}" ]]; then
      old_json=$(git show "HEAD:pkgs/${pkg}/${file}" 2>/dev/null || echo '{}')
      json_diff_summary "$pkg" "$old_json" "pkgs/${pkg}/${file}"
      return 0
    fi
  done
}

build_commit_msg() {
  local pkg="$1" diffs="$2"
  local count first
  count=$(grep -c . <<< "$diffs" || true)
  first=$(head -n 1 <<< "$diffs")

  if [[ "$count" -eq 1 ]]; then
    if [[ "$first" == "${pkg}: "* ]]; then
      printf 'chore(%s): %s\n' "$pkg" "${first#"${pkg}: "}"
    else
      printf 'chore(%s): %s\n' "$pkg" "$first"
    fi
  elif [[ "$count" -gt 1 ]]; then
    printf 'chore(%s): update %d variants\n\n' "$pkg" "$count"
    while IFS= read -r line; do
      printf -- '- %s\n' "$line"
    done <<< "$diffs"
  else
    printf 'chore(%s): update package sources\n' "$pkg"
  fi
}

FAILED_PKGS=()
UPDATED_PKGS=()
LOG_DIR=$(mktemp -d)
trap 'rm -rf "$LOG_DIR"' EXIT

append_summary "## Package Update Report" ""

shopt -s nullglob
SCRIPTS=(pkgs/*/update.sh)
shopt -u nullglob
[[ "${#SCRIPTS[@]}" -gt 0 ]] || die "no pkgs/*/update.sh scripts found"

for script in "${SCRIPTS[@]}"; do
  pkg=$(basename "$(dirname "$script")")
  [[ "$TARGET" == "all" || "$TARGET" == "$pkg" ]] || continue

  pkg_log="${LOG_DIR}/${pkg}.log"
  log_info "Checking ${pkg}..."

  if ! bash "$script" >"$pkg_log" 2>&1; then
    cat "$pkg_log" >&2
    printf '::error file=%s::%s updater script failed\n' "$script" "$pkg"
    append_summary "### :x: \`${pkg}\` (updater failed, rolled back)" '```' "$(tail -n 30 "$pkg_log")" '```' ""
    rollback_pkg "$pkg"
    FAILED_PKGS+=("$pkg")
    continue
  fi
  cat "$pkg_log"

  if [[ -z "$(git status --porcelain -- "pkgs/${pkg}")" ]]; then
    log_ok "${pkg}: already up-to-date"
    append_summary "- :heavy_minus_sign: \`${pkg}\`: already up-to-date"
    continue
  fi

  mapfile -t targets < <(pkg_targets "$pkg")
  build_out_file="${LOG_DIR}/${pkg}.out"
  log_info "Verifying ${pkg} flake evaluation & native build (${#targets[@]} target(s))..."
  if ! nix flake check --no-build --all-systems --accept-flake-config >"$pkg_log" 2>&1; then
    cat "$pkg_log" >&2
    printf '::error title=%s flake check failed::Rolled back pkgs/%s cleanly\n' "$pkg" "$pkg"
    append_summary "### :x: \`${pkg}\` (flake check failed, rolled back)" '```' "$(tail -n 40 "$pkg_log")" '```' ""
    rollback_pkg "$pkg"
    FAILED_PKGS+=("$pkg")
    continue
  fi

  : >"$pkg_log"
  : >"$build_out_file"
  if [[ "${#targets[@]}" -gt 0 ]]; then
    nix_targets=("${targets[@]/#/.#}")
    if ! nix build --accept-flake-config --no-link --print-out-paths "${nix_targets[@]}" >"$build_out_file" 2>"$pkg_log"; then
      cat "$pkg_log" >&2
      printf '::error title=%s build failed::Rolled back pkgs/%s cleanly\n' "$pkg" "$pkg"
      append_summary "### :x: \`${pkg}\` (build failed, rolled back)" '```' "$(tail -n 40 "$pkg_log")" '```' ""
      rollback_pkg "$pkg"
      FAILED_PKGS+=("$pkg")
      continue
    fi
  fi

  out_paths=$(cat "$build_out_file" || true)
  if [[ -n "$CACHE_PATHS_FILE" && -n "$out_paths" && "$DRY_RUN" != "true" ]]; then
    printf '%s\n' "$out_paths" >> "$CACHE_PATHS_FILE"
  fi

  diffs=$(compute_pkg_diff "$pkg" || true)
  if [[ "$DRY_RUN" == "true" ]]; then
    log_ok "[dry-run] ${pkg} verified cleanly; reverting workspace"
    append_summary "- :white_check_mark: \`${pkg}\` (dry-run verified): ${diffs:-updated}"
    rollback_pkg "$pkg"
    UPDATED_PKGS+=("$pkg")
  else
    msg=$(build_commit_msg "$pkg" "$diffs")
    git add -- "pkgs/${pkg}"
    git commit -m "$msg"
    log_ok "${pkg}: committed cleanly"
    append_summary "- :white_check_mark: \`${pkg}\`: $(head -n 1 <<< "$msg")"
    UPDATED_PKGS+=("$pkg")
  fi
done

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  if [[ "${#UPDATED_PKGS[@]}" -gt 0 && "$DRY_RUN" != "true" ]]; then
    printf 'updated=true\nsha=%s\n' "$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"
  else
    printf 'updated=false\nsha=\n' >> "$GITHUB_OUTPUT"
  fi
fi

if [[ "${#FAILED_PKGS[@]}" -gt 0 ]]; then
  die "the following package update(s) failed verification and were rolled back: ${FAILED_PKGS[*]}"
fi
