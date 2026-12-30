{
  lib,
  stdenvNoCC,
  bash,
  coreutils,
  curl,
  findutils,
  gawk,
  gnugrep,
  gnused,
  gnutar,
  jq,
  makeWrapper,
  ncurses,
  pv,
  shellcheck,
  util-linux,
  zstd,
}:

stdenvNoCC.mkDerivation rec {
  pname = "mcx";
  version = "2.0.0";
  src = ./.;

  nativeBuildInputs = [
    makeWrapper
    shellcheck
  ];

  doCheck = true;

  checkPhase = ''
    runHook preCheck
    shellcheck -S warning -x -s bash -P src src/main.sh
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    install -Dm644 config.json "$out/share/mcx/config.json"
    install -Dm755 src/main.sh "$out/lib/mcx/main.sh"
    install -Dm644 src/ui.sh "$out/lib/mcx/ui.sh"
    install -Dm644 src/config.sh "$out/lib/mcx/config.sh"
    install -Dm644 src/discover.sh "$out/lib/mcx/discover.sh"
    install -Dm644 src/backup.sh "$out/lib/mcx/backup.sh"
    install -Dm644 src/restore.sh "$out/lib/mcx/restore.sh"
    install -Dm644 src/upload.sh "$out/lib/mcx/upload.sh"
    install -Dm644 src/test.sh "$out/lib/mcx/test.sh"

    makeWrapper "${lib.getExe bash}" "$out/bin/mcx" \
      --add-flags "$out/lib/mcx/main.sh" \
      --set MCX_VERSION "${version}" \
      --set MCX_BIN "$out/bin/mcx" \
      --set MCX_LIB_DIR "$out/lib/mcx" \
      --set MCX_DEFAULT_CONFIG "$out/share/mcx/config.json" \
      --prefix PATH : "${
        lib.makeBinPath [
          coreutils
          curl
          findutils
          gawk
          gnugrep
          gnused
          gnutar
          jq
          ncurses
          pv
          util-linux
          zstd
        ]
      }"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    tmp_home="$(mktemp -d)"
    trap 'rm -rf "$tmp_home"' EXIT
    HOME="$tmp_home" XDG_DATA_HOME="$tmp_home/.local/share" XDG_CONFIG_HOME="$tmp_home/.config" XDG_STATE_HOME="$tmp_home/.local/state" "$out/bin/mcx" --test
    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Headless Minecraft backup, restore, and upload utility";
    license = licenses.mit;
    maintainers = [
      {
        name = "git404x";
        github = "git404x";
      }
    ];
    platforms = platforms.linux;
    mainProgram = "mcx";
  };
}
