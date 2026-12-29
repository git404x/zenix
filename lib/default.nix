{ lib }:
{
  cacheSettings = zenix: (import "${zenix}/flake.nix").nixConfig;

  applyOverlay =
    {
      overlay,
      pkgs,
    }:
    let
      overlayFinal = (pkgs // ourPackages) // {
        callPackage = pkgs.newScope overlayFinal;
      };
      ourPackages = overlay overlayFinal pkgs;
    in
    ourPackages;

  pkgOverlay =
    dir: name:
    let
      customOverlay = dir + "/overlay.nix";
      defaultPkg = dir + "/default.nix";
    in
    if builtins.pathExists customOverlay then
      import customOverlay
    else if builtins.pathExists defaultPkg then
      final: _prev: { ${name} = final.callPackage dir { }; }
    else
      _final: _prev: { };

  pkgDirectories =
    pkgsRoot:
    lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir pkgsRoot));

  availablePackages =
    pkgs:
    lib.filterAttrs (_: drv: lib.isDerivation drv && lib.meta.availableOn pkgs.stdenv.hostPlatform drv);
}
