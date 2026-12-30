# shellcheck shell=bash

mcx_run_self_tests() {
  local self_bin="${MCX_BIN:-$MCX_LIB_DIR/main.sh}"
  _MCX_TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mcx-test.XXXXXX")"
  local tmp_root="$_MCX_TEST_ROOT"

  _test_cleanup() {
    [[ -n "${_MCX_TEST_ROOT:-}" ]] || return 0
    chmod -R u+rwx "$_MCX_TEST_ROOT" 2>/dev/null || true
    rm -rf "$_MCX_TEST_ROOT"
    _MCX_TEST_ROOT=""
  }
  trap _test_cleanup RETURN

  local passed=0
  _assert_eq() {
    local exp="$1" act="$2" msg="$3"
    if [[ "$exp" != "$act" ]]; then
      ui_err "test failed: $msg (expected='$exp', actual='$act')"
      return 1
    fi
    ((passed += 1))
  }

  _assert_has() {
    local hay="$1" needle="$2" msg="$3"
    if [[ "$hay" != *"$needle"* ]]; then
      ui_err "test failed: $msg (missing '$needle')"
      return 1
    fi
    ((passed += 1))
  }

  _assert_lacks() {
    local hay="$1" needle="$2" msg="$3"
    if [[ "$hay" == *"$needle"* ]]; then
      ui_err "test failed: $msg (unexpected '$needle')"
      return 1
    fi
    ((passed += 1))
  }

  local target_cmd=("$self_bin")
  [[ -x "$self_bin" ]] || target_cmd=(bash "$MCX_LIB_DIR/main.sh")

  ui_info "mcx --test (isolated: $tmp_root)"

  # 1. CLI metadata checks
  local raw_ver wrap_ver help_out
  raw_ver="$(env -u MCX_VERSION bash "$MCX_LIB_DIR/main.sh" --version)"
  _assert_eq "mcx unknown version" "$raw_ver" "raw version fallback"

  wrap_ver="$("${target_cmd[@]}" --version)"
  _assert_has "$wrap_ver" "mcx " "cli --version output"

  help_out="$("${target_cmd[@]}" --help)"
  _assert_has "$help_out" "--dry-run" "cli --help documents dry-run"
  _assert_has "$help_out" "--test" "cli --help documents test"
  _assert_has "$help_out" "restore" "cli --help documents restore"

  if "${target_cmd[@]}" --unknown-flag >/dev/null 2>&1; then
    ui_err "test failed: invalid flag returned 0"
    return 1
  fi
  ((passed += 1))

  # 2. Empty workspace failure
  local empty_home="$tmp_root/empty"
  mkdir -p "$empty_home"
  if env HOME="$empty_home" XDG_DATA_HOME="$empty_home/.local/share" XDG_CONFIG_HOME="$empty_home/.config" XDG_STATE_HOME="$empty_home/.local/state" "${target_cmd[@]}" >/dev/null 2>&1; then
    ui_err "test failed: empty workspace should fail"
    return 1
  fi
  ((passed += 1))

  # 3. Fixture tree for client, server, and XDG config override
  local h="$tmp_root/home" xdg="$tmp_root/home/.local/share" cfg="$tmp_root/home/.config" st="$tmp_root/home/.local/state" sys="$tmp_root/sys_mc"
  local srv="$xdg/minecraft/alpha" bdest="$xdg/minecraft/backups"
  mkdir -p \
    "$cfg/mcx" "$st" \
    "$h/.minecraft/saves/world1" "$h/.minecraft/config" "$h/.minecraft/XaeroWorldMap" \
    "$h/.minecraft/sessions" "$h/.minecraft/crash_assistant" \
    "$srv/world" "$srv/mods" "$srv/cache" "$srv/logs" \
    "$srv/crash-reports" "$srv/libraries" "$srv/versions" \
    "$srv/.fabric" "$srv/.mixin.out" "$srv/plugins/spark/tmp" \
    "$sys/realm"

  cat >"$cfg/mcx/config.json" <<'JSON'
{
  "zstd_level": 3,
  "keep": 2
}
JSON

  printf 'level\n' >"$h/.minecraft/saves/world1/level.dat"
  printf 'lang=en\n' >"$h/.minecraft/options.txt"
  printf 'k=v\n' >"$h/.minecraft/config/mod.toml"
  printf 'map\n' >"$h/.minecraft/XaeroWorldMap/region.bin"
  printf 'tok\n' >"$h/.minecraft/sessions/secret"
  printf 'err\n' >"$h/.minecraft/crash_assistant/c.log"
  : >"$h/.minecraft/ignore.xwmc"
  : >"$h/.minecraft/ignore.outdated"

  printf 'motd=test\n' >"$srv/server.properties"
  printf 'eula=true\n' >"$srv/eula.txt"
  printf 'data\n' >"$srv/world/level.dat"
  printf 'jar\n' >"$srv/server.jar"
  printf 'mod\n' >"$srv/mods/mod.jar"
  printf 'log\n' >"$srv/logs/latest.log"
  printf 'tmp\n' >"$srv/plugins/spark/tmp/s.tmp"
  printf 'motd=realm\n' >"$sys/realm/server.properties"

  local env_prefix=(env HOME="$h" XDG_DATA_HOME="$xdg" XDG_CONFIG_HOME="$cfg" XDG_STATE_HOME="$st" MC_SYSTEM_DIR="$sys" MCX_NO_SYSTEMD=1)

  # 4. Config layering and target discovery
  local cfg_out disc_out
  cfg_out="$("${env_prefix[@]}" "${target_cmd[@]}" config)"
  _assert_has "$cfg_out" '"zstd_level": 3' "layered config overrides zstd_level"

  disc_out="$("${env_prefix[@]}" "${target_cmd[@]}" discover)"
  _assert_has "$disc_out" "alpha (server)" "discovers user server"
  _assert_has "$disc_out" "realm (server)" "discovers system server"
  _assert_has "$disc_out" "minecraft (saves)" "discovers client saves"
  _assert_has "$disc_out" "minecraft (configs)" "discovers client configs"
  _assert_has "$disc_out" "minecraft (xaero)" "discovers client xaero"

  # 5. Dry-run leaves zero disk changes
  local dry_out
  dry_out="$("${env_prefix[@]}" "${target_cmd[@]}" backup --all --live --no-upload --dry-run)"
  _assert_has "$dry_out" "[dry-run]" "dry-run reports planned archives"
  if [[ -e "$bdest" ]]; then
    ui_err "test failed: dry-run created $bdest on disk"
    return 1
  fi
  ((passed += 1))

  # 6. Full backup + sha256 + zstd verification + exclude rules
  "${env_prefix[@]}" "${target_cmd[@]}" backup --all --live --no-upload -y -q

  local saves_arc configs_arc xaero_arc srv_arc
  saves_arc="$(compgen -G "$bdest/minecraft_saves_*.tar.zst" | head -n 1 || true)"
  configs_arc="$(compgen -G "$bdest/minecraft_configs_*.tar.zst" | head -n 1 || true)"
  xaero_arc="$(compgen -G "$bdest/minecraft_xaero_*.tar.zst" | head -n 1 || true)"
  srv_arc="$(compgen -G "$bdest/alpha_server_*.tar.zst" | head -n 1 || true)"

  for a in "$saves_arc" "$configs_arc" "$xaero_arc" "$srv_arc"; do
    [[ -s "$a" && -s "${a}.sha256" ]] || {
      ui_err "test failed: missing archive or sha256: $a"
      return 1
    }
    zstd -tq "$a"
    (cd "$(dirname "$a")" && sha256sum -c "$(basename "${a}.sha256")" >/dev/null)
    ((passed += 1))
  done

  local saves_ls configs_ls srv_ls
  saves_ls="$(tar --zstd -tf "$saves_arc")"
  _assert_has "$saves_ls" "saves/world1/level.dat" "saves includes world"

  configs_ls="$(tar --zstd -tf "$configs_arc")"
  _assert_has "$configs_ls" "options.txt" "configs includes options.txt"
  _assert_has "$configs_ls" "config/mod.toml" "configs includes config/"
  _assert_lacks "$configs_ls" "sessions/" "configs excludes sessions"
  _assert_lacks "$configs_ls" "crash_assistant/" "configs excludes crash_assistant"
  _assert_lacks "$configs_ls" "ignore.xwmc" "configs excludes *.xwmc"
  _assert_lacks "$configs_ls" "ignore.outdated" "configs excludes *.outdated"

  srv_ls="$(tar --zstd -tf "$srv_arc")"
  _assert_has "$srv_ls" "./server.properties" "server includes server.properties"
  _assert_has "$srv_ls" "./world/level.dat" "server includes world"
  _assert_lacks "$srv_ls" "mods/" "server excludes mods"
  _assert_lacks "$srv_ls" "logs/" "server excludes logs"
  _assert_lacks "$srv_ls" "server.jar" "server excludes *.jar"
  _assert_lacks "$srv_ls" "plugins/spark/tmp" "server excludes spark/tmp"

  # 7. Restore verification, pre-restore snapshot, and mods preservation
  printf 'corrupt\n' >"$srv/world/level.dat"
  printf 'mod_new\n' >"$srv/mods/mod.jar"
  "${env_prefix[@]}" "${target_cmd[@]}" restore "$srv_arc" --target "$srv" -y -q
  _assert_eq "data" "$(cat "$srv/world/level.dat")" "restore recovers world data"
  _assert_eq "mod_new" "$(cat "$srv/mods/mod.jar")" "restore preserves existing mods"
  local snap_arc
  snap_arc="$(compgen -G "$bdest/alpha_pre-restore_*.tar.zst" | head -n 1 || true)"
  [[ -s "$snap_arc" ]] || {
    ui_err "test failed: missing pre-restore snapshot"
    return 1
  }
  ((passed += 1))

  # 8. List and prune verification
  local list_out
  list_out="$("${env_prefix[@]}" "${target_cmd[@]}" list)"
  _assert_has "$list_out" "alpha_server_" "list shows server backup"

  touch "$bdest/alpha_server_2020-01-01_00-00-00.tar.zst"
  touch "$bdest/alpha_server_2020-01-01_00-00-00.tar.zst.sha256"
  "${env_prefix[@]}" "${target_cmd[@]}" prune "alpha_server_" --keep 1 -y -q
  if [[ -e "$bdest/alpha_server_2020-01-01_00-00-00.tar.zst" ]]; then
    ui_err "test failed: old archive was not pruned"
    return 1
  fi
  ((passed += 1))

  # 9. Corrupted sha256 fails restore cleanly
  printf 'badhash  %s\n' "$(basename "$srv_arc")" >"${srv_arc}.sha256"
  if "${env_prefix[@]}" "${target_cmd[@]}" restore "$srv_arc" --target "$srv" -y -q >/dev/null 2>&1; then
    ui_err "test failed: tampered checksum allowed restore"
    return 1
  fi
  ((passed += 1))

  ui_ok "mcx self-test passed ($passed assertions)"
}
