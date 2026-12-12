# native zen-browser derivation for zenix
{ lib
, stdenv
, fetchzip
, wrapFirefox
, autoPatchelfHook
, wrapGAppsHook3
, makeDesktopItem
, copyDesktopItems
, gtk3
, alsa-lib
, curl
, libva
, pciutils
, libGL
, pipewire
, p11-kit
,
}:

let
  versions = lib.importJSON ./versions.json;
  sys = stdenv.hostPlatform.system;

  mkZen =
    { variant ? "beta"
    , variantName ? if variant == "twilight" then "Zen Browser (Twilight)" else "Zen Browser"
    , nameSuffix ? if variant == "twilight" then "-twilight" else ""
    ,
    }:
    let
      variantMap = versions.${variant};
      variantData =
        variantMap.${sys} or (throw "zen-browser: unsupported platform '${sys}' for ${variant}");
      pname = "zen-browser${nameSuffix}";
      inherit (variantData) version;

      unwrapped = stdenv.mkDerivation {
        pname = "${pname}-unwrapped";
        inherit version;

        src = fetchzip {
          inherit (variantData) url hash;
        };

        nativeBuildInputs = [
          wrapGAppsHook3
          autoPatchelfHook
          copyDesktopItems
        ];

        buildInputs = [
          gtk3
          alsa-lib
        ];

        runtimeDependencies = [
          curl
          libva.out
          pciutils
          libGL
          pipewire
        ];

        appendRunpaths = [
          "${libGL}/lib"
          "${pipewire}/lib"
        ];

        desktopItems = [
          (makeDesktopItem {
            name = "zen${nameSuffix}";
            desktopName = variantName;
            genericName = "Web Browser";
            comment = "Experience tranquillity while browsing the web";
            exec = "zen${nameSuffix} %u";
            icon = "zen${nameSuffix}";
            terminal = false;
            categories = [
              "Network"
              "WebBrowser"
            ];
            mimeTypes = [
              "text/html"
              "text/xml"
              "application/xhtml+xml"
              "application/vnd.mozilla.xul+xml"
              "x-scheme-handler/http"
              "x-scheme-handler/https"
              "application/pdf"
            ];
            startupWMClass = "zen${nameSuffix}";
            actions = {
              new-window = {
                name = "New Window";
                exec = "zen${nameSuffix} --new-window %u";
              };
              new-private-window = {
                name = "New Private Window";
                exec = "zen${nameSuffix} --private-window %u";
              };
            };
          })
        ];

        installPhase = ''
          runHook preInstall

          mkdir -p $out/lib/zen $out/bin
          cp -r * $out/lib/zen/
          ln -s $out/lib/zen/zen $out/bin/zen${nameSuffix}

          for size in 16 32 48 64 128; do
            if [ -f browser/chrome/icons/default/default$size.png ]; then
              install -Dm644 browser/chrome/icons/default/default$size.png \
                $out/share/icons/hicolor/''${size}x''${size}/apps/zen${nameSuffix}.png
            fi
          done

          runHook postInstall
        '';

        passthru = {
          inherit gtk3;
          binaryName = "zen${nameSuffix}";
          applicationName = "zen${nameSuffix}";
          libName = "zen";
          ffmpegSupport = true;
          alsaSupport = true;
          pipewireSupport = true;
          gssSupport = true;
        };

        meta = with lib; {
          description = "${variantName} - Experience tranquillity while browsing the web";
          homepage = "https://zen-browser.app";
          license = licenses.mpl20;
          platforms = builtins.attrNames variantMap;
          mainProgram = "zen${nameSuffix}";
        };
      };

      wrapped = wrapFirefox (unwrapped // { version = "9999"; }) {
        inherit pname version;
        libName = "zen";
        extraPolicies = {
          SecurityDevices = {
            "System Trust" = "${p11-kit}/lib/pkcs11/p11-kit-trust.so";
          };
        };
      };
    in
    {
      inherit wrapped unwrapped;
    };

  beta = mkZen { variant = "beta"; };
  twilight = mkZen { variant = "twilight"; };
in
{
  default = beta.wrapped;
  beta = beta.wrapped;
  twilight = twilight.wrapped;
  unwrapped = beta.unwrapped;
  beta-unwrapped = beta.unwrapped;
  twilight-unwrapped = twilight.unwrapped;
}
