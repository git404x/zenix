{
  zenix,
  nixpkgsConfig ? null,
}:
final: _prev:
let
  inherit (final) stdenv;
  inherit (stdenv.hostPlatform) system;
  isCross = stdenv.buildPlatform != stdenv.hostPlatform;

  config =
    if nixpkgsConfig == null then
      zenix.inputs.nixpkgs.legacyPackages.${system}.config
    else if builtins.isAttrs nixpkgsConfig && builtins.isList (nixpkgsConfig.imports or null) then
      (final.lib.evalModules {
        modules = nixpkgsConfig.imports;
        class = "nixpkgsConfig";
      }).config
    else
      nixpkgsConfig;

  prevPkgs =
    if isCross then
      import "${zenix.inputs.nixpkgs}" {
        inherit config;
        localSystem = stdenv.buildPlatform;
        crossSystem = stdenv.hostPlatform;
      }
    else
      import "${zenix.inputs.nixpkgs}" {
        inherit config;
        localSystem = zenix.inputs.nixpkgs.legacyPackages.${system}.stdenv.hostPlatform;
      };

  ourOverlay = zenix.overlays.default;
  overlayFinal = (ourPkgs // prevPkgs) // {
    callPackage = prevPkgs.newScope overlayFinal;
  };
  ourPkgs = ourOverlay overlayFinal prevPkgs;
in
ourPkgs
