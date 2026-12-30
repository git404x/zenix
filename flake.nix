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
      ...
    }:
    let
      zenix = self;
      inherit (nixpkgs) lib;
      zenixLib = import ./lib { inherit lib; };
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = lib.genAttrs systems;
    in
    {
      nixosModules = import ./modules {
        inherit zenix;
        isHomeManager = false;
      };

      homeModules = import ./modules {
        inherit zenix;
        isHomeManager = true;
      };

      overlays = {
        default = import ./overlays { inherit zenix; };
        cache-friendly = import ./overlays/cache-friendly.nix { inherit zenix; };
      };

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        zenixLib.availablePackages pkgs (
          zenixLib.applyOverlay {
            overlay = self.overlays.default;
            inherit pkgs;
          }
        )
      );

      apps = forAllSystems (system: {
        update =
          (import ./lib/update {
            inherit zenix;
            pkgs = nixpkgs.legacyPackages.${system};
          }).app;
      });

      checks = forAllSystems (
        system:
        import ./checks {
          inherit zenix system;
          pkgs = nixpkgs.legacyPackages.${system};
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);
    };

  nixConfig = {
    extra-substituters = [ "https://zenix.cachix.org" ];
    extra-trusted-public-keys = [
      "zenix.cachix.org-1:XIEPazmpBbwqrKQ4s81YFRX+79FAkbkLrw5eVHrZi48="
    ];
  };
}
