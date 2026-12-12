let
  f = builtins.getFlake (toString ../.);
  inherit (f.inputs.nixpkgs) lib;

  runners = {
    x86_64-linux = "ubuntu-latest";
    aarch64-linux = "ubuntu-26.04-arm";
  };
in
lib.concatLists (
  lib.mapAttrsToList
    (
      sys: pkgsSet:
      lib.concatLists (
        lib.mapAttrsToList
          (
            pkg: drv:
            lib.optional (lib.isDerivation drv && runners ? ${sys} && pkg != "default") {
              name = "${pkg} (${sys})";
              slug = lib.replaceStrings [ "_" "." " " ] [ "-" "-" "-" ] "${pkg}-${sys}";
              system = sys;
              runner = runners.${sys};
              target = "packages.${sys}.${pkg}";
              drv = builtins.unsafeDiscardStringContext drv.drvPath;
            }
          )
          pkgsSet
      )
    )
    (f.packages or { })
)
