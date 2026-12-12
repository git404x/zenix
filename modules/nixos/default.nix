{ self, lib }:
let
  zenixLib = import ../../lib { inherit lib; };

  commonModules = {
    cache = import ../common/cache.nix { isHomeManager = false; };
    overlay = import ../common/overlay.nix {
      inherit self;
      isHomeManager = false;
    };
    registry = import ../common/registry.nix { inherit self; };
  };

  pkgModules = zenixLib.discoverModules {
    pkgsRoot = ../../pkgs;
    isHomeManager = false;
  };

  allModules = commonModules // pkgModules;
in
allModules
  // {
  default = _: {
    imports = builtins.attrValues allModules;
  };
}
