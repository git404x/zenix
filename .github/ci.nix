let
  pkgEnv = builtins.getEnv "CI_PKG";
  pkg = if pkgEnv == "" then null else pkgEnv;
  zenix = builtins.getFlake (toString ../.);
  inherit (zenix.inputs.nixpkgs) lib;
  sys = builtins.currentSystem;
  pkgs = zenix.inputs.nixpkgs.legacyPackages.${sys};
  dir = "${zenix}/pkgs/${toString pkg}";

  overlayFn =
    if pkg == null then
      zenix.overlays.default
    else if builtins.pathExists (dir + "/overlay.nix") then
      import (dir + "/overlay.nix")
    else if builtins.pathExists (dir + "/default.nix") then
      final: _prev: { ${pkg} = final.callPackage dir { }; }
    else
      _final: _prev: { };

  overlayFinal = (ourPkgs // pkgs) // {
    callPackage = pkgs.newScope overlayFinal;
  };
  ourPkgs = overlayFn overlayFinal pkgs;
  drvs = lib.filterAttrs (
    _: drv: lib.isDerivation drv && lib.meta.availableOn pkgs.stdenv.hostPlatform drv
  ) ourPkgs;

  dedup = lib.foldlAttrs (
    acc: name: drv:
    let
      drvPath = builtins.unsafeDiscardStringContext drv.drvPath;
    in
    if builtins.any (x: x.drvPath == drvPath) acc then acc else acc ++ [ { inherit name drvPath; } ]
  ) [ ] drvs;
in
map (x: "packages.${sys}.${x.name}") dedup
