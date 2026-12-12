{ self }:
{ config, lib, ... }:
let
  cfg = config.zenix.registry;
in
{
  options.zenix.registry.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = "Whether to pin zenix in the system Nix flake registry.";
  };

  config = lib.mkIf cfg.enable {
    nix.registry.zenix.flake = self;
  };
}
