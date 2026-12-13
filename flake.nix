{
  description = "zenix: personal and community nix package repository";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
    }:
    let
      zenix = self;
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = lib.genAttrs systems;

      nixosModules = {
        default = import ./modules/nixos { inherit self; };
        brave = import ./pkgs/brave/module.nix { isHomeManager = false; };
        zen-browser = import ./pkgs/zen/module.nix { isHomeManager = false; };
      };

      homeModules = {
        default = import ./modules/home-manager { inherit self; };
        brave = import ./pkgs/brave/module.nix { isHomeManager = true; };
        zen-browser = import ./pkgs/zen/module.nix {
          isHomeManager = true;
          inherit home-manager;
        };
      };
    in
    {
      inherit nixosModules homeModules;
      homeManagerModules = homeModules;

      inherit (import "${zenix}/flake.nix") nixConfig;

      overlays = {
        default = import ./overlays { inherit zenix; };
        cache-friendly = import ./overlays/cache-friendly.nix { inherit zenix; };
      };

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          ourOverlay = self.overlays.default;
          overlayFinal = (ourPkgs // pkgs) // {
            callPackage = pkgs.newScope overlayFinal;
          };
          ourPkgs = ourOverlay overlayFinal pkgs;
          built = lib.filterAttrs (
            _: drv: lib.isDerivation drv && lib.meta.availableOn pkgs.stdenv.hostPlatform drv
          ) ourPkgs;
        in
        built // lib.optionalAttrs (built ? zen) { default = built.zen; }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };

  nixConfig = {
    extra-substituters = [ "https://zenix.cachix.org" ];
    extra-trusted-public-keys = [
      "zenix.cachix.org-1:XIEPazmpBbwqrKQ4s81YFRX+79FAkbkLrw5eVHrZi48="
    ];
  };
}
