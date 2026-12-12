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
    { self
    , nixpkgs
    , home-manager
    ,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = lib.genAttrs systems;
      overlays.default = import ./overlays { inherit lib; };
    in
    {
      inherit overlays;

      nixosModules = import ./modules/nixos { inherit self lib; };
      homeModules = import ./modules/home-manager { inherit self lib home-manager; };

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          final = pkgs.extend self.overlays.default;
          overlayPkgs = self.overlays.default final pkgs;
          built = lib.filterAttrs
            (
              _: drv: lib.isDerivation drv && lib.meta.availableOn pkgs.stdenv.hostPlatform drv
            )
            overlayPkgs;
        in
        built // lib.optionalAttrs (built ? zen) { default = built.zen; }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixpkgs-fmt);
    };

  nixConfig = {
    extra-substituters = [ "https://zenix.cachix.org" ];
    extra-trusted-public-keys = [
      "zenix.cachix.org-1:XIEPazmpBbwqrKQ4s81YFRX+79FAkbkLrw5eVHrZi48="
    ];
  };
}
