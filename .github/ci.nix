let
  pkgEnv = builtins.getEnv "CI_PKG";
  pkg = if pkgEnv == "" then null else pkgEnv;
  zenix = builtins.getFlake (toString ../.);
  inherit (zenix.inputs.nixpkgs) lib;
  zenixLib = import "${zenix}/lib" { inherit lib; };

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
      if
        !(lib.isDerivation drv)
        || lib.hasSuffix "-unwrapped" name
        || builtins.any (x: x.drvPath == drvPath) acc
      then
        acc
      else
        acc ++ [ { inherit name drvPath sys; } ]
    ) [ ] attrs;

  pkgTargets =
    sys:
    let
      pkgs = zenix.inputs.nixpkgs.legacyPackages.${sys};
      allPkgs = zenixLib.applyOverlay {
        overlay = zenix.overlays.default;
        inherit pkgs;
      };
      overlayFinal = (pkgs // allPkgs) // {
        callPackage = pkgs.newScope overlayFinal;
      };
      pkgOnly = (zenixLib.pkgOverlay "${zenix}/pkgs/${toString pkg}" (toString pkg)) overlayFinal pkgs;
      avail = zenixLib.availablePackages pkgs (builtins.intersectAttrs pkgOnly allPkgs);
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
