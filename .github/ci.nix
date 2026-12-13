let
  pkgEnv = builtins.getEnv "CI_PKG";
  pkg = if pkgEnv == "" then null else pkgEnv;
  zenix = builtins.getFlake (toString ../.);
  inherit (zenix.inputs.nixpkgs) lib;

  runners = {
    x86_64-linux = "ubuntu-latest";
    aarch64-linux = "ubuntu-26.04-arm";
  };

  dedupByDrv =
    sys: attrs:
    lib.foldlAttrs (
      acc: name: drv:
      let
        drvPath = builtins.unsafeDiscardStringContext drv.drvPath;
      in
      if !(lib.isDerivation drv) || name == "default" || builtins.any (x: x.drvPath == drvPath) acc then
        acc
      else
        acc ++ [ { inherit name drvPath sys; } ]
    ) [ ] attrs;

  pkgTargets =
    sys:
    let
      pkgs = zenix.inputs.nixpkgs.legacyPackages.${sys};
      dir = "${zenix}/pkgs/${toString pkg}";
      overlayFn =
        if builtins.pathExists (dir + "/overlay.nix") then
          import (dir + "/overlay.nix")
        else if builtins.pathExists (dir + "/default.nix") then
          final: _prev: { ${pkg} = final.callPackage dir { }; }
        else
          _final: _prev: { };
      overlayFinal = (ourPkgs // pkgs) // {
        callPackage = pkgs.newScope overlayFinal;
      };
      ourPkgs = overlayFn overlayFinal pkgs;
      avail = lib.filterAttrs (_: drv: lib.meta.availableOn pkgs.stdenv.hostPlatform drv) (
        lib.filterAttrs (_: lib.isDerivation) ourPkgs
      );
    in
    map (x: "packages.${sys}.${x.name}") (dedupByDrv sys avail);

  ciMatrix = lib.concatLists (
    lib.mapAttrsToList (
      sys: pkgsSet:
      if !(runners ? ${sys}) then
        [ ]
      else
        map (x: {
          name = "${x.name} (${sys})";
          slug = lib.replaceStrings [ "_" "." " " ] [ "-" "-" "-" ] "${x.name}-${sys}";
          system = sys;
          runner = runners.${sys};
          target = "packages.${sys}.${x.name}";
        }) (dedupByDrv sys pkgsSet)
    ) (zenix.packages or { })
  );
in
if pkg != null then pkgTargets builtins.currentSystem else ciMatrix
