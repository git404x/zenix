{ zenix, ... }:
{ config, lib, ... }:
let
  cfg = config.zenix.registry;
in
{
  options.zenix.registry.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = "Whether to register zenix in nix.registry.";
  };

  config = lib.mkIf cfg.enable {
    nix.registry.zenix.flake = zenix;
  };
}
