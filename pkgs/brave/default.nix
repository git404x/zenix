{
  lib,
  pkgs,
  stdenv,
}:
let
  versions = lib.importJSON ./versions.json;
  system = stdenv.hostPlatform.system;
in
lib.mapAttrs (
  pname: perArch:
  let
    cfg = perArch.${system} or (throw "pkgs/brave: unsupported system '${system}' for '${pname}'");
  in
  pkgs.callPackage ./brave.nix (
    cfg
    // {
      inherit pname;
      platforms = builtins.attrNames perArch;
    }
  )
) versions
