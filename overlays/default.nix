{ zenix }:
let
  inherit (zenix.inputs.nixpkgs) lib;
  pkgsRoot = "${zenix}/pkgs";
  pkgNames = lib.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir pkgsRoot)
  );

  pkgOverlay =
    name:
    let
      dir = pkgsRoot + "/${name}";
      customOverlay = dir + "/overlay.nix";
      defaultPkg = dir + "/default.nix";
    in
    if builtins.pathExists customOverlay then
      import customOverlay
    else if builtins.pathExists defaultPkg then
      final: _prev: { ${name} = final.callPackage dir { }; }
    else
      _final: _prev: { };
in
lib.composeManyExtensions (map pkgOverlay pkgNames)
