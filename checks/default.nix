{
  zenix,
  pkgs,
  system,
}:
let
  inherit (zenix.inputs) nixpkgs home-manager;
  inherit (nixpkgs) lib;
  zenixLib = import "${zenix}/lib" { inherit lib; };
  pkgsRoot = "${zenix}/pkgs";

  pkgChecks = lib.pipe (zenixLib.pkgDirectories pkgsRoot) [
    (map (
      name:
      let
        checkFile = pkgsRoot + "/${name}/check.nix";
        imported = import checkFile;
      in
      lib.optionalAttrs (builtins.pathExists checkFile) {
        ${name} =
          if builtins.isFunction imported then
            imported {
              inherit
                zenix
                pkgs
                lib
                system
                ;
            }
          else
            imported;
      }
    ))
    lib.mergeAttrsList
  ];

  extraNixos = lib.concatMap (c: lib.optional (c ? nixos) c.nixos) (builtins.attrValues pkgChecks);
  extraHome = lib.concatMap (c: lib.optional (c ? home) c.home) (builtins.attrValues pkgChecks);
  standaloneChecks = lib.concatMapAttrs (
    name: c: lib.optionalAttrs (c ? drv) { ${name} = c.drv; }
  ) pkgChecks;

  nixosEval = lib.nixosSystem {
    inherit system;
    modules = [
      zenix.nixosModules.default
      home-manager.nixosModules.home-manager
      {
        system.stateVersion = "25.05";
        fileSystems."/" = {
          device = "nodev";
          fsType = "ext4";
        };
        boot.loader.grub.enable = false;
        nixpkgs.config.allowUnfree = true;
        users.users.ci.isNormalUser = true;
        home-manager = {
          useGlobalPkgs = true;
          users.ci = {
            imports = [ zenix.homeModules.default ];
            home.stateVersion = "25.05";
          };
        };
      }
    ]
    ++ extraNixos;
  };

  homeEval = home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      zenix.homeModules.default
      {
        home = {
          username = "ci";
          homeDirectory = "/home/ci";
          stateVersion = "25.05";
        };
        nix.package = pkgs.nix;
        nixpkgs.config.allowUnfree = true;
      }
    ]
    ++ extraHome;
  };

  checkAssertions =
    label: assertions:
    let
      failed = map (x: x.message) (builtins.filter (x: !x.assertion) assertions);
    in
    if failed == [ ] then
      true
    else
      throw "${label} assertions failed:\n- ${lib.concatStringsSep "\n- " failed}";

  nixConfig = zenixLib.cacheSettings zenix;
  expectedSubstituter = builtins.head nixConfig.extra-substituters;
  expectedKey = builtins.head nixConfig.extra-trusted-public-keys;

  hasCache =
    cfg:
    builtins.elem expectedSubstituter (cfg.nix.settings.extra-substituters or [ ])
    && builtins.elem expectedKey (cfg.nix.settings.extra-trusted-public-keys or [ ]);

  coreOk =
    hasCache nixosEval.config
    && hasCache homeEval.config
    && (nixosEval.config.nix.registry.zenix.flake or null) == zenix
    && (homeEval.config.nix.registry.zenix.flake or null) == zenix
    && !nixosEval.config.home-manager.users.ci.zenix.overlay.enable;
in
{
  updater =
    (import "${zenix}/lib/update" {
      inherit zenix pkgs;
    }).package;

  modules =
    assert coreOk;
    assert checkAssertions "NixOS" nixosEval.config.assertions;
    assert checkAssertions "Home Manager" homeEval.config.assertions;
    pkgs.runCommand "zenix-modules-check" { } ''
      touch "$out"
    '';
}
// standaloneChecks
