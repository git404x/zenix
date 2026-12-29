{
  zenix,
  isHomeManager ? false,
  ...
}:
{ config, lib, ... }:
let
  cfg = config.zenix.cache;
  zenixLib = import "${zenix}/lib" { inherit lib; };
  nixConfig = zenixLib.cacheSettings zenix;
  primaryCache = builtins.head nixConfig.extra-substituters;
  hasNixPackage = !isHomeManager || ((config.nix.package or null) != null);
in
{
  options.zenix.cache.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = "Whether to configure ${primaryCache} as a Nix binary cache.";
  };

  config = lib.mkIf (cfg.enable && hasNixPackage) {
    nix.settings = {
      inherit (nixConfig) extra-substituters extra-trusted-public-keys;
    };
  };
}
