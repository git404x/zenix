{ lib, pkgs, ... }:
let
  versions = lib.importJSON ./versions.json;
  variants = lib.mapAttrs
    (
      pname: platforms: pkgs.callPackage ./brave.nix { inherit pname platforms; }
    )
    versions;
in
variants // { default = variants.brave; }
