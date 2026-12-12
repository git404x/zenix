{ lib
, stdenv
, fetchurl
, dpkg
, buildPackages
, alsa-lib
, at-spi2-atk
, at-spi2-core
, atk
, cairo
, cups
, dbus
, expat
, fontconfig
, freetype
, gdk-pixbuf
, glib
, gtk3
, gtk4
, libX11
, libXcomposite
, libXcursor
, libXdamage
, libXext
, libXfixes
, libXi
, libXrandr
, libXrender
, libXScrnSaver
, libXtst
, libdrm
, libgbm
, libuuid
, libxcb
, libxkbcommon
, libxshmfence
, nspr
, nss
, pango
, pipewire
, udev
, wayland
, xdg-utils
, coreutils
, zlib
, snappy
, libkrb5
, qt6
, pulseSupport ? stdenv.hostPlatform.isLinux
, libpulseaudio
, libGL
, vulkanSupport ? true
, addDriverRunpath
, pname
, platforms
, commandLineArgs ? ""
,
}:

let
  sys = stdenv.hostPlatform.system;
  platformData =
    platforms.${sys} or (throw "brave: unsupported platform '${sys}' for ${pname}");
  inherit (platformData) version url hash;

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
    pipewire
    udev
    wayland
    libxcb
    zlib
    snappy
    libkrb5
    qt6.qtbase
  ]
  ++ lib.optional pulseSupport libpulseaudio;

  rpath = lib.makeLibraryPath deps + ":" + lib.makeSearchPathOutput "lib" "lib64" deps;
  binpath = lib.makeBinPath [
    xdg-utils
    coreutils
  ];

in
stdenv.mkDerivation {
  inherit pname version;

  src = fetchurl { inherit url hash; };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontPatchELF = true;

  nativeBuildInputs = [
    dpkg
    (buildPackages.wrapGAppsHook3.override { makeWrapper = buildPackages.makeShellWrapper; })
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

    # Resolve launcher script via /usr/bin/* before removing $out/usr
    LINK_TARGET=$(readlink "$out/usr/bin/"* | head -n 1)
    LINK_TARGET="''${LINK_TARGET#/}"
    LAUNCHER_PATH="$out/''${LINK_TARGET#../../}"
    EXE_NAME=$(basename "$LAUNCHER_PATH")

    # Move share to output
    mv $out/usr/share $out/share || true
    rm -rf $out/usr $out/etc

    # Find the installation directory
    TARGET_OPT=$(find $out/opt/brave.com -mindepth 1 -maxdepth 1 -type d | head -n 1)

    # Fix internal absolute /opt symlinks (e.g. beta channel compatibility symlinks)
    for item in "$TARGET_OPT"/*; do
      if [ -L "$item" ]; then
        tgt=$(readlink "$item")
        case "$tgt" in
          /opt/*) ln -sf "$out$tgt" "$item" ;;
        esac
      fi
    done

    mkdir -p $out/bin

    # Patch shell launcher wrapper (not the ELF binary)
    substituteInPlace "$LAUNCHER_PATH" \
      --replace-fail /bin/bash ${stdenv.shell} \
      --replace-fail 'CHROME_WRAPPER' 'WRAPPER'

    # Link main executable and alias to pname
    ln -sf "$LAUNCHER_PATH" "$out/bin/$EXE_NAME"
    if [ "$EXE_NAME" != "${pname}" ]; then
      ln -sf "$out/bin/$EXE_NAME" "$out/bin/${pname}"
    fi

    for binary in "$TARGET_OPT"/{brave,chrome_crashpad_handler,chrome-management-service}; do
      if [ -f "$binary" ]; then
        if patchelf --print-interpreter "$binary" >/dev/null 2>&1 || patchelf --print-rpath "$binary" >/dev/null 2>&1; then
          patchelf \
            --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
            --set-rpath "${rpath}" "$binary" || true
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

    # install icons
    for size in 16 24 32 48 64 128 256; do
      if [ -f $TARGET_OPT/product_logo_$size.png ]; then
        mkdir -p $out/share/icons/hicolor/''${size}x''${size}/apps
        ln -sf $TARGET_OPT/product_logo_$size.png $out/share/icons/hicolor/''${size}x''${size}/apps/${pname}.png
      fi
    done

    ln -sf ${xdg-utils}/bin/xdg-settings $TARGET_OPT/xdg-settings
    ln -sf ${xdg-utils}/bin/xdg-mime $TARGET_OPT/xdg-mime

    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : ${rpath}
      --prefix PATH : ${binpath}
      --set CHROME_WRAPPER "${pname}"
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}"
      ${lib.optionalString vulkanSupport "--prefix XDG_DATA_DIRS : \"${addDriverRunpath.driverLink}/share\""}
      --add-flags ${lib.escapeShellArg commandLineArgs}
    )
  '';

  meta = with lib; {
    homepage = "https://brave.com/";
    description = "Privacy-oriented browser - ${pname}";
    license = licenses.mpl20;
    platforms = builtins.attrNames platforms;
    mainProgram = pname;
  };
}
