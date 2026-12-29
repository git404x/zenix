{
  zenix,
  pkgs,
}:
let
  inherit (pkgs) lib;
  rawUpdater = pkgs.writers.writePython3Bin "zenix-update" {
    libraries = [ ];
    doCheck = true;
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./updater.py);

  updater = pkgs.symlinkJoin {
    name = "zenix-update";
    paths = [ rawUpdater ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/zenix-update \
        --suffix PATH : ${
          lib.makeBinPath [
            pkgs.git
            pkgs.nix
          ]
        }
    '';
    meta.mainProgram = "zenix-update";
  };
in
{
  package = updater;

  app = {
    type = "app";
    program = lib.getExe updater;
    meta.description = "Update zenix packages declaratively from spec.json or update.nix";
  };

  # Helpers exposed to custom pkgs/<name>/update.nix expressions via `updateLib`
  inherit (pkgs) nix-update writeShellScript;
  inherit (pkgs.writers) writePython3Bin;
  inherit zenix;
  mkNixUpdate =
    {
      name ? "package",
      args ? { },
    }:
    pkgs.writeShellScript "update-${name}" ''
      exec ${lib.escapeShellArgs (pkgs.nix-update-script args)} "$@"
    '';
}
