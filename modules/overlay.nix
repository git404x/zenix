{
  zenix,
  isHomeManager ? false,
  ...
}:
{
  config,
  lib,
  options,
  pkgs,
  ...
}@args:
let
  cfg = config.zenix.overlay;
  zenixLib = import "${zenix}/lib" { inherit lib; };
  primaryCache = builtins.head (zenixLib.cacheSettings zenix).extra-substituters;
  useGlobal = isHomeManager && (args.osConfig.home-manager.useGlobalPkgs or false);
  canApply =
    options ? nixpkgs
    && options.nixpkgs ? overlays
    && !(options.nixpkgs.overlays.internal or false)
    && !useGlobal;

  configType =
    if options ? nixpkgs && options.nixpkgs ? config then
      options.nixpkgs.config.type
    else
      lib.types.attrsOf lib.types.anything;

  selectedOverlay =
    if cfg.onTopOf == "flake-nixpkgs" then
      import "${zenix}/overlays/cache-friendly.nix" {
        inherit zenix;
        nixpkgsConfig = cfg.flakeNixpkgs.config;
      }
    else
      zenix.overlays.default;
in
{
  options.zenix.overlay = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = !useGlobal;
      example = false;
      description = "Whether to apply zenix's overlay to nixpkgs.overlays.";
    };

    onTopOf = lib.mkOption {
      type = lib.types.enum [
        "flake-nixpkgs"
        "user-pkgs"
      ];
      default = "flake-nixpkgs";
      example = "user-pkgs";
      description = ''
        Whether to evaluate zenix packages atop zenix's own nixpkgs (for binary cache hits)
        or atop the consumer's pkgs.
      '';
    };

    flakeNixpkgs.config = lib.mkOption {
      type = configType;
      default = pkgs.config;
      defaultText = lib.literalExpression "pkgs.config";
      example = lib.literalExpression "{ allowUnfree = true; }";
      description = "nixpkgs.config passed to zenix's nixpkgs when onTopOf is flake-nixpkgs.";
    };
  };

  config = lib.mkIf (cfg.enable && canApply) {
    nixpkgs.overlays = [ selectedOverlay ];

    warnings = lib.mkIf (cfg.onTopOf == "user-pkgs" && (config.zenix.cache.enable or false)) [
      "zenix: ${primaryCache} may miss cache when zenix.overlay.onTopOf = \"user-pkgs\" and consumer nixpkgs differs."
    ];
  };
}
