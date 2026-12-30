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
  brave-unwrapped = bravePackages.brave.unwrapped;
  brave-beta-unwrapped = bravePackages.brave-beta.unwrapped;
  brave-origin-unwrapped = bravePackages.brave-origin.unwrapped;
  brave-origin-beta-unwrapped = bravePackages.brave-origin-beta.unwrapped;
}
