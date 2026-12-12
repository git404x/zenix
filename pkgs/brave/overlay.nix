final: _prev:
let
  bravePackages = final.callPackage ./default.nix { };
in
{
  inherit bravePackages;
  brave = bravePackages.brave;
  brave-browser = bravePackages.default;
  brave-beta = bravePackages.brave-beta;
  brave-origin = bravePackages.brave-origin;
  brave-origin-beta = bravePackages.brave-origin-beta;
}
