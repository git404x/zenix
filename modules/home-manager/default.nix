{ self
, lib
, home-manager
,
}:
let
  zenixLib = import ../../lib { inherit lib; };

  commonModules = {
    cache = import ../common/cache.nix { isHomeManager = true; };
    overlay = import ../common/overlay.nix {
      inherit self;
      isHomeManager = true;
    };
    registry = import ../common/registry.nix { inherit self; };
  };

  pkgModules = zenixLib.discoverModules {
    pkgsRoot = ../../pkgs;
    isHomeManager = true;
    inherit home-manager;
  };

  allModules = commonModules // pkgModules;
in
allModules
  // {
  default = _: {
    imports = builtins.attrValues allModules;
  };
}
