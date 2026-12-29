let
  sharedCfg = {
    enable = true;
    extensions = [ { id = "cjpalhdlnbpafiamejdnhcphjbkeiagm"; } ];
  };
in
{
  nixos =
    { config, ... }:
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
      ];
    };

  home =
    { config, ... }:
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
      ];
    };
}
