{
  lib,
  writeShellApplication,
  gum,
  jq,
  git,
}:

writeShellApplication {
  name = "nix-install";
  runtimeInputs = [
    gum
    jq
    git
  ];
  text = builtins.readFile ./nix-install.sh;
  meta = {
    description = "Interactive NixOS & Home Manager TUI installer";
    platforms = lib.platforms.linux;
    mainProgram = "nix-install";
  };
}
