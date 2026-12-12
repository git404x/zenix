{ isHomeManager ? false
, ...
}:
{ config
, lib
, ...
}:
let
  cfg = config.zenix.cache;
  nixCfg = (import ../../flake.nix).nixConfig;
  hasNixPackage = !isHomeManager || ((config.nix.package or null) != null);
in
{
  options.zenix.cache.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = "Whether to add zenix.cachix.org to Nix binary caches.";
  };

  config = lib.mkIf (cfg.enable && hasNixPackage) {
    nix.settings = {
      inherit (nixCfg) extra-substituters extra-trusted-public-keys;
    };
  };
}
