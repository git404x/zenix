{ zenix }:
let
  inherit (zenix.inputs.nixpkgs) lib;
  zenixLib = import "${zenix}/lib" { inherit lib; };
  pkgsRoot = "${zenix}/pkgs";
in
lib.composeManyExtensions (
  map (name: zenixLib.pkgOverlay (pkgsRoot + "/${name}") name) (zenixLib.pkgDirectories pkgsRoot)
)
