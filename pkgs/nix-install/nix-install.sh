#!/usr/bin/env bash
set -euo pipefail

# Argument Parsing
DRY_RUN=false
FLAKE_DIR="${NIX_INSTALL_FLAKE:-.}"
DEST_SUBDIR="${NIX_INSTALL_DEST_SUBDIR:-dotfiles}"
DISKO_FLAKE="${NIX_INSTALL_DISKO_FLAKE:-github:nix-community/disko}"
HM_FLAKE="${NIX_INSTALL_HM_FLAKE:-github:nix-community/home-manager}"

usage() {
  cat <<EOF
NixOS TUI Installer Wizard

Usage: nix-install [OPTIONS]

Options:
  -f, --flake <dir>     Path to NixOS flake directory (default: .)
  -d, --dest <subdir>   Target subdir under /home/<user> (default: dotfiles)
  -n, --dry-run         Simulate execution without modifying disk
  -h, --help            Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  -f | --flake)
    [[ $# -ge 2 ]] || { echo "[ERROR] missing path for $1" >&2; exit 1; }
    FLAKE_DIR="$2"
    shift 2
    ;;
  -d | --dest)
    [[ $# -ge 2 ]] || { echo "[ERROR] missing value for $1" >&2; exit 1; }
    DEST_SUBDIR="$2"
    shift 2
    ;;
  -n | --dry-run)
    DRY_RUN=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "[ERROR] Unknown argument: $1" >&2
    usage >&2
    exit 1
    ;;
  esac
done

# UI Helpers
ui_title() {
  gum style --foreground 212 --bold -- "$1"
  echo ""
}
ui_info() {
  echo ""
  gum style --foreground 46 -- "[INFO] $1"
}
ui_warn() { gum style --foreground 208 -- "[WARN] $1"; }
ui_error() { gum style --foreground 196 -- "[ERROR] $1" >&2; }
ui_success() {
  echo ""
  gum style --foreground 46 -- "[OK] $1"
}
ui_confirm() { gum confirm "$1"; }

run_logged() {
  local label="$1"
  shift
  if ! "$@" 2>&1 | tee -a "$LOG_FILE"; then
    ui_error "$label failed! Check $LOG_FILE for details."
    return 1
  fi
}

# Initialization & Validation
if $DRY_RUN; then
  ui_title "NixOS Installer (DRY-RUN MODE)"
  ui_warn "Running in safe mode. No disks will be formatted and no files will be overwritten."
else
  ui_title "NixOS Installer"
fi

if [[ ! -f "$FLAKE_DIR/flake.nix" ]]; then
  ui_warn "flake.nix not found in $FLAKE_DIR."
  exit 1
fi
cd "$FLAKE_DIR"

LOG_DIR="${NIX_INSTALL_LOG_DIR:-${TMPDIR:-/tmp}/nix-install-logs}"
mkdir -p "$LOG_DIR"
chmod 700 "$LOG_DIR"
LOG_FILE="$LOG_DIR/install-$(date +%Y%m%d-%H%M%S).log"
ui_warn "Output is logged to: $LOG_FILE"
echo ""

# Host & User
gum style --foreground 212 ">> Select NixOS Host:" >&2
HOST=$(nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]' | gum choose || true)
[[ -z "$HOST" ]] && exit 0

gum style --foreground 212 ">> Select Home-Manager Profile:" >&2
USERNAME=$(nix eval --json .#homeConfigurations --apply builtins.attrNames | jq -r '.[]' | gum choose || true)
[[ -z "$USERNAME" ]] && exit 0

DOTFILES_DEST="/home/$USERNAME/${DEST_SUBDIR#/}"

# Select Tasks
gum style --foreground 212 ">> Select tasks:" >&2
TASKS=$(gum choose --no-limit \
  "Format Disk (Disko)" \
  "Generate Hardware Config" \
  "Install NixOS" \
  "Install Home-Manager" \
  "Setup Secure Boot" || true)
[[ -z "$TASKS" ]] && exit 0

echo ""

# Task Execution
while IFS= read -r task; do
  case "$task" in
  "Format Disk (Disko)")
    ui_info "Partitioning with Disko (hosts/$HOST/disko.nix)..."
    if [[ ! -f "./hosts/$HOST/disko.nix" ]]; then
      ui_error "disko.nix not found for $HOST!"
      exit 1
    elif $DRY_RUN; then
      ui_warn "[DRY-RUN] Would run: sudo nix run $DISKO_FLAKE -- --mode disko ./hosts/$HOST/disko.nix"
    else
      run_logged "Disko" sudo nix run "$DISKO_FLAKE" -- --mode disko "./hosts/$HOST/disko.nix"
    fi
    ;;
  "Generate Hardware Config")
    ui_info "Generating hardware config..."
    target="./hosts/$HOST/hardware.nix"

    if $DRY_RUN; then
      ui_warn "[DRY-RUN] Would run: sudo nixos-generate-config --no-filesystems --root /mnt"
      ui_warn "[DRY-RUN] Would copy /mnt/etc/nixos/hardware-configuration.nix to $target"
    else
      run_logged "nixos-generate-config" sudo nixos-generate-config --no-filesystems --root /mnt
      if [[ ! -d "./hosts/$HOST" ]]; then
        ui_info "Detected new host. Creating directory ./hosts/$HOST/"
        mkdir -p "./hosts/$HOST"
      fi
      if [[ -f "$target" ]]; then
        if ui_confirm "$target already exists. Overwrite?"; then
          cp /mnt/etc/nixos/hardware-configuration.nix "$target"
          ui_info "Overwritten $target"
        else
          ui_warn "Skipped overwriting $target"
        fi
      else
        cp /mnt/etc/nixos/hardware-configuration.nix "$target"
        ui_info "Copied hardware config to $target"
      fi
    fi
    ;;
  "Install NixOS")
    ui_info "Installing NixOS (.#$HOST)..."
    if $DRY_RUN; then
      ui_warn "[DRY-RUN] Would run: sudo nixos-install --flake .#$HOST --no-root-passwd"
      ui_warn "[DRY-RUN] Would run: sudo nixos-enter -c 'passwd root' & 'passwd $USERNAME'"
      ui_warn "[DRY-RUN] Would copy flake to /mnt$DOTFILES_DEST"
    else
      run_logged "nixos-install" sudo nixos-install --flake ".#$HOST" --no-root-passwd

      gum style --foreground 212 ">> Enter new password for root:"
      sudo nixos-enter -c "passwd root"

      gum style --foreground 212 ">> Enter new password for $USERNAME:"
      sudo nixos-enter -c "passwd $USERNAME"

      ui_info "Copying flake to persistent storage..."
      sudo mkdir -p "/mnt$(dirname "$DOTFILES_DEST")"
      sudo rm -rf "/mnt$DOTFILES_DEST"
      sudo cp -a . "/mnt$DOTFILES_DEST"
      run_logged "dotfiles chown" sudo nixos-enter -- sh -c "chown -R '$USERNAME':\"\$(id -gn '$USERNAME')\" '$DOTFILES_DEST'"
    fi
    ;;
  "Install Home-Manager")
    ui_info "Installing Home-Manager (.#$USERNAME)..."
    if $DRY_RUN; then
      ui_warn "[DRY-RUN] Would run: sudo nixos-enter -- su - $USERNAME -c 'nix run $HM_FLAKE -- switch --flake $DOTFILES_DEST#$USERNAME'"
    else
      run_logged "Home-Manager" sudo nixos-enter -- su - "$USERNAME" -c "nix run '$HM_FLAKE' -- switch --flake '$DOTFILES_DEST#$USERNAME'"
    fi
    ;;
  "Setup Secure Boot")
    ui_info "Enrolling Lanzaboote Secure Boot keys..."
    if $DRY_RUN; then
      ui_warn "[DRY-RUN] Would run: sudo sbctl create-keys && sbctl enroll-keys -m"
    elif ! sudo nixos-enter -c "command -v sbctl >/dev/null 2>&1"; then
      ui_warn "sbctl not present in installed system; skipping Secure Boot enrollment."
    else
      run_logged "Secure Boot" sudo nixos-enter -c "sbctl create-keys && sbctl enroll-keys -m"
    fi
    ;;
  esac
done <<<"$TASKS"

ui_success "Installation finished! Check $LOG_FILE for details."
