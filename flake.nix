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

      overlays.default = final: _prev: {
        bravePackages = final.callPackage ./pkgs/brave/default.nix { };
        brave = final.bravePackages.brave;
        brave-beta = final.bravePackages.brave-beta;
        brave-origin = final.bravePackages.brave-origin;
        brave-origin-beta = final.bravePackages.brave-origin-beta;

        zenPackages = final.callPackage ./pkgs/zen/default.nix { };
        zen-browser = final.zenPackages.default;
        zen-browser-beta = final.zenPackages.beta;
        zen-browser-twilight = final.zenPackages.twilight;

        prism-launcher = final.callPackage ./pkgs/prism-launcher/default.nix { };
      };

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          bravePackages = pkgs.callPackage ./pkgs/brave/default.nix { };
          zenPackages = pkgs.callPackage ./pkgs/zen/default.nix { };
          prismLauncher = pkgs.callPackage ./pkgs/prism-launcher/default.nix { };
        in
        (builtins.removeAttrs bravePackages [
          "override"
          "overrideDerivation"
        ])
        // {
          default = bravePackages.brave-origin;
          zen-browser = zenPackages.default;
          zen-browser-beta = zenPackages.beta;
          zen-browser-twilight = zenPackages.twilight;
          prism-launcher = prismLauncher;
        }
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
