{
  zenix,
  isHomeManager ? false,
}:
let
  inherit (zenix.inputs.nixpkgs) lib;
  pkgsRoot = "${zenix}/pkgs";
  pkgNames = lib.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir pkgsRoot)
  );
  targetFile = if isHomeManager then "hm.nix" else "nixos.nix";

  evalModule =
    path:
    let
      fn = import path;
      args = if builtins.isFunction fn then builtins.functionArgs fn else { };
      callArgs =
        lib.optionalAttrs (args ? zenix) { inherit zenix; }
        // lib.optionalAttrs (args ? isHomeManager) { inherit isHomeManager; }
        // lib.optionalAttrs (args ? home-manager) { inherit (zenix.inputs) home-manager; };
    in
    if args ? zenix || args ? isHomeManager || args ? home-manager then fn callArgs else path;

  pkgModule =
    name:
    let
      dir = pkgsRoot + "/${name}";
      specific = dir + "/${targetFile}";
      shared = dir + "/module.nix";
    in
    if builtins.pathExists specific then
      [ (lib.nameValuePair name (evalModule specific)) ]
    else if builtins.pathExists shared then
      let
        fn = import shared;
        args = if builtins.isFunction fn then builtins.functionArgs fn else { };
      in
      # Plain { config, pkgs, lib, ... }: modules apply to NixOS unless parameterized
      if !isHomeManager || (args ? isHomeManager) then
        [ (lib.nameValuePair name (evalModule shared)) ]
      else
        [ ]
    else
      [ ];

  coreModules = {
    cache = import ./cache.nix { inherit zenix isHomeManager; };
    overlay = import ./overlay.nix { inherit zenix isHomeManager; };
    registry = import ./registry.nix { inherit zenix; };
  };

  allModules = coreModules // lib.listToAttrs (lib.concatMap pkgModule pkgNames);
in
allModules
// {
  default = _: {
    imports = builtins.attrValues allModules;
  };
}
