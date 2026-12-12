{ self
, isHomeManager ? false
,
}:
{ config
, lib
, options
, ...
}@args:
let
  cfg = config.zenix.overlay;
  useGlobal = isHomeManager && (args.osConfig.home-manager.useGlobalPkgs or false);
  canApply = options ? nixpkgs && options.nixpkgs ? overlays && !useGlobal;
in
{
  options.zenix.overlay.enable = lib.mkOption {
    type = lib.types.bool;
    default = !useGlobal;
    example = false;
    description = "Whether to inject zenix.overlays.default into nixpkgs.overlays.";
  };

  config = lib.mkIf (cfg.enable && canApply) {
    nixpkgs.overlays = [ self.overlays.default ];
  };
}
