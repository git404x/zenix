{
  lib,
  writeShellApplication,
  coreutils,
  gum,
  jq,
}:

writeShellApplication {
  name = "nix-install";
  runtimeInputs = [
    coreutils
    gum
    jq
  ];
  text = builtins.readFile ./nix-install.sh;
  meta = {
    description = "Interactive NixOS & Home Manager TUI installer";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    maintainers = [
      {
        name = "git404x";
        github = "git404x";
      }
    ];
    mainProgram = "nix-install";
  };
}
