final: _prev:
let
  bravePackages = final.callPackage ./. { };
in
{
  inherit bravePackages;
  inherit (bravePackages)
    brave
    brave-beta
    brave-origin
    brave-origin-beta
    ;
  brave-browser = bravePackages.brave;
}
