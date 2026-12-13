{
  zenix,
  isHomeManager ? false,
  ...
}:
{ config, lib, ... }:
let
  cfg = config.zenix.cache;
  inherit (zenix) nixConfig;
  hasNixPackage = !isHomeManager || ((config.nix.package or null) != null);
in
{
  options.zenix.cache.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = "Whether to configure zenix.cachix.org as a Nix binary cache.";
  };

  config = lib.mkIf (cfg.enable && hasNixPackage) {
    nix.settings =
      if isHomeManager then
        {
          inherit (nixConfig) extra-substituters extra-trusted-public-keys;
        }
      else
        {
          substituters = nixConfig.extra-substituters;
          trusted-public-keys = nixConfig.extra-trusted-public-keys;
        };
  };
}
