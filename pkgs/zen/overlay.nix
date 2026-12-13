final: _prev:
let
  zenPackages = final.callPackage ./. { };
in
{
  inherit zenPackages;
  zen = zenPackages.default;
  zen-browser = zenPackages.default;
  zen-beta = zenPackages.beta;
  zen-browser-beta = zenPackages.beta;
  zen-twilight = zenPackages.twilight;
  zen-browser-twilight = zenPackages.twilight;
  zen-unwrapped = zenPackages.default.unwrapped;
  zen-browser-unwrapped = zenPackages.default.unwrapped;
}
