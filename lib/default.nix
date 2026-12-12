{ lib }:
let
  pkgDirs =
    pkgsRoot:
    lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir pkgsRoot));

  callModule =
    { path
    , isHomeManager
    , home-manager ? null
    ,
    }:
    let
      fn = import path;
      args = if builtins.isFunction fn then builtins.functionArgs fn else { };
    in
    if args ? isHomeManager then
      fn
        (
          {
            inherit isHomeManager;
          }
          // lib.optionalAttrs (args ? home-manager) { inherit home-manager; }
        )
    else
      path;
in
{
  inherit pkgDirs;

  discoverOverlays =
    pkgsRoot:
    lib.composeManyExtensions (
      lib.concatLists (
        map
          (
            name:
            let
              dir = pkgsRoot + "/${name}";
              overlayFile = dir + "/overlay.nix";
              defaultFile = dir + "/default.nix";
            in
            if builtins.pathExists overlayFile then
              [ (import overlayFile) ]
            else if builtins.pathExists defaultFile then
              [ (final: _prev: { ${name} = final.callPackage dir { }; }) ]
            else
              [ ]
          )
          (pkgDirs pkgsRoot)
      )
    );

  discoverModules =
    { pkgsRoot
    , isHomeManager
    , home-manager ? null
    ,
    }:
    let
      targetFile = if isHomeManager then "hm.nix" else "nixos.nix";
    in
    lib.listToAttrs (
      lib.concatLists (
        map
          (
            name:
            let
              dir = pkgsRoot + "/${name}";
              specific = dir + "/${targetFile}";
              shared = dir + "/module.nix";
            in
            if builtins.pathExists specific then
              [
                (lib.nameValuePair name (callModule {
                  path = specific;
                  inherit isHomeManager home-manager;
                }))
              ]
            else if builtins.pathExists shared then
              let
                fn = import shared;
                args = if builtins.isFunction fn then builtins.functionArgs fn else { };
              in
              # plain { config, pkgs, lib, ... }: module.nix defaults to NixOS-only unless it explicitly takes isHomeManager
              if !isHomeManager || (args ? isHomeManager) then
                [
                  (lib.nameValuePair name (callModule {
                    path = shared;
                    inherit isHomeManager home-manager;
                  }))
                ]
              else
                [ ]
            else
              [ ]
          )
          (pkgDirs pkgsRoot)
      )
    );
}
