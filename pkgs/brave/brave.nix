{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  buildPackages,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  atk,
  cairo,
  cups,
  dbus,
  expat,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  gtk4,
  libX11,
  libXcomposite,
  libXcursor,
  libXdamage,
  libXext,
  libXfixes,
  libXi,
  libXrandr,
  libXrender,
  libXScrnSaver,
  libXtst,
  libdrm,
  libgbm,
  libuuid,
  libxcb,
  libxkbcommon,
  libxshmfence,
  nspr,
  nss,
  pango,
  pipewire,
  udev,
  wayland,
  xdg-utils,
  coreutils,
  zlib,
  snappy,
  libkrb5,
  libva,
  pciutils,
  qt6,
  speechd-minimal,
  vulkan-loader,
  pulseSupport ? stdenv.hostPlatform.isLinux,
  libpulseaudio,
  libGL,
  libvaSupport ? stdenv.hostPlatform.isLinux,
  enableVideoAcceleration ? libvaSupport,
  vulkanSupport ? true,
  enableVulkan ? false,
  addDriverRunpath,
  pname,
  version,
  hash,
  url,
  platforms ? [
    "x86_64-linux"
    "aarch64-linux"
  ],
  commandLineArgs ? [ ],
}:

let
  flagArgs =
    if builtins.isList commandLineArgs then
      commandLineArgs
    else
      lib.filter (s: s != "") (lib.splitString " " commandLineArgs);

  baseEnableFeatures =
    lib.optionals enableVideoAcceleration [
      "AcceleratedVideoDecodeLinuxGL"
      "AcceleratedVideoEncoder"
    ]
    ++ lib.optional enableVulkan "Vulkan";

  baseDisableFeatures = [
    "OutdatedBuildDetector"
  ]
  ++ lib.optionals enableVideoAcceleration [ "UseChromeOSDirectVideoDecoder" ];

  splitFlagValues =
    prefix: args:
    let
      matched = lib.filter (lib.hasPrefix prefix) args;
      rest = lib.filter (arg: !(lib.hasPrefix prefix arg)) args;
      values = lib.concatMap (
        arg: lib.filter (s: s != "") (lib.splitString "," (lib.removePrefix prefix arg))
      ) matched;
    in
    {
      inherit values rest;
    };

  parsedEnable = splitFlagValues "--enable-features=" flagArgs;
  parsedDisable = splitFlagValues "--disable-features=" parsedEnable.rest;
  mergedEnableFeatures = lib.unique (baseEnableFeatures ++ parsedEnable.values);
  mergedDisableFeatures = lib.unique (baseDisableFeatures ++ parsedDisable.values);
  remainingFlagArgs = parsedDisable.rest;

  deps = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups
    dbus
    expat
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    gtk4
    libdrm
    libX11
    libGL
    libxkbcommon
    libXScrnSaver
    libXcomposite
    libXcursor
    libXdamage
    libXext
    libXfixes
    libXi
    libXrandr
    libXrender
    libxshmfence
    libXtst
    libuuid
    libgbm
    nspr
    nss
    pango
    pciutils
    pipewire
    speechd-minimal
    udev
    wayland
    libxcb
    vulkan-loader
    zlib
    snappy
    libkrb5
    qt6.qtbase
  ]
  ++ lib.optional pulseSupport libpulseaudio
  ++ lib.optional libvaSupport libva;

  rpath = lib.makeLibraryPath deps + ":" + lib.makeSearchPathOutput "lib" "lib64" deps;
  binpath = lib.makeBinPath [
    xdg-utils
    coreutils
  ];

  unwrapped = stdenv.mkDerivation {
    pname = "${pname}-unwrapped";
    inherit version;

    src = fetchurl { inherit url hash; };

    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;
    dontPatchELF = true;

    nativeBuildInputs = [
      dpkg
    ];

    buildInputs = [
      glib
      gtk3
      gtk4
    ];

    installPhase = ''
      runHook preInstall

      mkdir -p $out
      dpkg --fsys-tarfile $src | tar --extract --no-same-owner --no-same-permissions -C $out

      # Move share to output and remove /usr and dangling /etc cron symlinks
      mv $out/usr/share $out/share || true

      # Resolve the real launcher script from /usr/bin symlink before cleaning /usr
      TARGET_OPT=$(find $out/opt/brave.com -mindepth 1 -maxdepth 1 -type d | head -n 1)
      LAUNCHER_LINK=$(find $out/usr/bin -mindepth 1 -maxdepth 1 -type l | head -n 1)
      test -n "$TARGET_OPT" && test -n "$LAUNCHER_LINK"
      EXE_NAME=$(basename "$(readlink "$LAUNCHER_LINK")")
      LAUNCHER_PATH="$TARGET_OPT/$EXE_NAME"
      test -f "$LAUNCHER_PATH"

      rm -rf $out/usr $out/etc
      mkdir -p $out/bin

      # Replace absolute shell path in wrapper script
      substituteInPlace "$LAUNCHER_PATH" \
        --replace-fail /bin/bash ${stdenv.shell} \
        --replace-fail 'CHROME_WRAPPER' 'WRAPPER'

      # Rewrite internal /opt/* symlinks inside package directory to Nix store paths
      while IFS= read -r -d "" link; do
        target=$(readlink "$link")
        if [[ "$target" == /opt/* ]]; then
          ln -sf "$out$target" "$link"
        fi
      done < <(find "$TARGET_OPT" -type l -print0)

      # Link main executable and alias to pname directly (avoid double-wrapping symlinks)
      ln -sf "$LAUNCHER_PATH" "$out/bin/$EXE_NAME"
      if [ "$EXE_NAME" != "${pname}" ]; then
        ln -sf "$LAUNCHER_PATH" "$out/bin/${pname}"
      fi

      for binary in "$LAUNCHER_PATH" "$TARGET_OPT/brave" "$TARGET_OPT/chrome_crashpad_handler"; do
        if [ -f "$binary" ]; then
          if patchelf --print-interpreter "$binary" >/dev/null 2>&1; then
            patchelf \
              --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
              --set-rpath "${rpath}" "$binary"
          elif patchelf --print-rpath "$binary" >/dev/null 2>&1; then
            patchelf --set-rpath "${rpath}" "$binary"
          fi
        fi
      done

      # Fix Exec paths in desktop entries
      for desktop_file in $out/share/applications/*.desktop; do
        sed -i "s|/usr/bin/[a-zA-Z0-9-]*|${pname}|g" "$desktop_file"

        # declare the Wayland appID / window class for compositors
        if ! grep -q "^StartupWMClass=" "$desktop_file"; then
          echo "StartupWMClass=${pname}" >> "$desktop_file"
        fi
      done

      # install icons (handles both product_logo_128.png and product_logo_128_beta.png)
      for size in 16 24 32 48 64 128 256; do
        for logo in "$TARGET_OPT"/product_logo_"$size"*.png; do
          if [ -f "$logo" ]; then
            mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
            ln -sf "$logo" "$out/share/icons/hicolor/''${size}x''${size}/apps/${pname}.png"
            break
          fi
        done
      done

      if [ -e "$TARGET_OPT/libvulkan.so.1" ]; then
        rm -f "$TARGET_OPT/libvulkan.so.1"
        ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" "$TARGET_OPT/libvulkan.so.1"
      fi

      ln -sf ${xdg-utils}/bin/xdg-settings $TARGET_OPT/xdg-settings
      ln -sf ${xdg-utils}/bin/xdg-mime $TARGET_OPT/xdg-mime

      runHook postInstall
    '';

    meta = with lib; {
      homepage = "https://brave.com/";
      description = "Privacy-oriented browser - ${pname}";
      license = licenses.mpl20;
      inherit platforms;
      maintainers = [
        {
          name = "git404x";
          github = "git404x";
        }
      ];
      mainProgram = pname;
    };
  };

in
stdenv.mkDerivation {
  inherit pname version;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontPatchELF = true;
  dontWrapGApps = true;

  nativeBuildInputs = [
    (buildPackages.wrapGAppsHook3.override { makeWrapper = buildPackages.makeShellWrapper; })
  ];

  buildInputs = [
    glib
    gtk3
    gtk4
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    ln -s ${unwrapped}/share $out/share

    runHook postInstall
  '';

  postFixup = ''
    for bin in ${unwrapped}/bin/*; do
      base=$(basename "$bin")
      makeShellWrapper "$bin" "$out/bin/$base" \
        "''${gappsWrapperArgs[@]}" \
        --prefix LD_LIBRARY_PATH : ${rpath} \
        --prefix PATH : ${binpath} \
        --set CHROME_WRAPPER "${pname}" \
        ${
          lib.optionalString (mergedEnableFeatures != [ ]) ''
            --add-flags "--enable-features=${lib.concatStringsSep "," mergedEnableFeatures}" \
          ''
        } \
        ${
          lib.optionalString (mergedDisableFeatures != [ ]) ''
            --add-flags "--disable-features=${lib.concatStringsSep "," mergedDisableFeatures}" \
          ''
        } \
        --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}" \
        ${lib.optionalString vulkanSupport "--prefix XDG_DATA_DIRS : \"${addDriverRunpath.driverLink}/share\""} \
        ${lib.concatMapStringsSep " " (arg: "--add-flags ${lib.escapeShellArg arg}") remainingFlagArgs}
    done
  '';

  passthru = {
    inherit unwrapped;
  };

  inherit (unwrapped) meta;
}
