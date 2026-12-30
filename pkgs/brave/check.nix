let
  sharedCfg = {
    enable = true;
    extensions = [ { id = "cjpalhdlnbpafiamejdnhcphjbkeiagm"; } ];
    commandLineArgs = [
      "--gtk-version=4"
      "--enable-features=CustomFeature"
    ];
  };
in
{
  nixos =
    { config, pkgs, ... }:
    {
      programs.brave-browser = sharedCfg;
      assertions = [
        {
          assertion =
            builtins.stringLength config.environment.etc."brave-origin/policies/managed/policy.json".text > 2;
          message = "pkgs/brave check: missing NixOS managed policy file";
        }
        {
          assertion = builtins.stringLength config.programs.brave-browser.package.drvPath > 0;
          message = "pkgs/brave check: NixOS package evaluation failed";
        }
        {
          assertion =
            (pkgs.brave-origin.override { inherit (sharedCfg) commandLineArgs; }).unwrapped.drvPath
            == pkgs.brave-origin.unwrapped.drvPath;
          message = "pkgs/brave check: commandLineArgs override altered unwrapped derivation";
        }
      ];
    };

  home =
    { config, pkgs, ... }:
    {
      programs.brave-browser = sharedCfg;
      assertions = [
        {
          assertion =
            builtins.stringLength
              config.xdg.configFile."BraveSoftware/Brave-Origin/External Extensions/cjpalhdlnbpafiamejdnhcphjbkeiagm.json".text
            > 2;
          message = "pkgs/brave check: missing Home Manager extension config";
        }
        {
          assertion = builtins.stringLength config.programs.brave-browser.package.drvPath > 0;
          message = "pkgs/brave check: Home Manager package evaluation failed";
        }
        {
          assertion =
            (pkgs.brave-origin.override { inherit (sharedCfg) commandLineArgs; }).unwrapped.drvPath
            == pkgs.brave-origin.unwrapped.drvPath;
          message = "pkgs/brave check: HM commandLineArgs override altered unwrapped derivation";
        }
      ];
    };
}
