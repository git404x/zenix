{
  lib,
  symlinkJoin,
  writeShellApplication,
  polkit_gnome,
  grim,
  slurp,
  wl-clipboard,
  libnotify,
  swappy,
  procps,
  coreutils,
  gawk,
  gnugrep,
  pulseaudio,
  wl-screenrec,
  cliphist,
  fuzzel,
  hyprlock,
  systemd,
  cage,
}:

let
  tools = {
    start-polkit-agent = writeShellApplication {
      name = "start-polkit-agent";
      text = "exec ${polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
    };

    screenshot = writeShellApplication {
      name = "screenshot";
      runtimeInputs = [
        grim
        slurp
        wl-clipboard
        libnotify
        swappy
        procps
        coreutils
      ];
      text = builtins.readFile ./screenshot.sh;
    };

    record-screen = writeShellApplication {
      name = "record-screen";
      runtimeInputs = [
        pulseaudio
        procps
        libnotify
        wl-screenrec
        slurp
        coreutils
      ];
      text = builtins.readFile ./record-screen.sh;
    };

    clipboard = writeShellApplication {
      name = "clipboard";
      runtimeInputs = [
        cliphist
        fuzzel
        wl-clipboard
        libnotify
        procps
        coreutils
        gawk
        gnugrep
      ];
      text = builtins.readFile ./clipboard.sh;
    };

    powermenu = writeShellApplication {
      name = "powermenu";
      runtimeInputs = [
        coreutils
        fuzzel
        hyprlock
        systemd
      ];
      text = builtins.readFile ./powermenu.sh;
    };

    cage-run = writeShellApplication {
      name = "cage-run";
      runtimeInputs = [
        cage
        fuzzel
      ];
      text = builtins.readFile ./cage-run.sh;
    };
  };
in
(symlinkJoin {
  name = "sysutils";
  paths = builtins.attrValues tools;
  postBuild = ''
    for cmd in screenshot record-screen clipboard powermenu; do
      "$out/bin/$cmd" --help >/dev/null
    done
  '';
  meta = {
    description = "Wayland/Hyprland desktop utility wrapper suite";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    maintainers = [
      {
        name = "git404x";
        github = "git404x";
      }
    ];
  };
})
// tools
