let
  sharedCfg = {
    enable = true;
    extensions = [
      {
        slug = "ublock-origin";
        id = "uBlock0@raymondhill.net";
      }
    ];
  };
in
{
  nixos =
    { config, ... }:
    {
      programs.zen-browser = sharedCfg;
      assertions = [
        {
          assertion = builtins.stringLength config.environment.etc."zen/policies/policies.json".text > 2;
          message = "pkgs/zen check: missing NixOS policy file";
        }
        {
          assertion = builtins.stringLength config.programs.zen-browser.package.drvPath > 0;
          message = "pkgs/zen check: NixOS package evaluation failed";
        }
      ];
    };

  home =
    { config, ... }:
    {
      programs.zen-browser = sharedCfg // {
        setAsDefaultBrowser = true;
      };
      assertions = [
        {
          assertion = (config.xdg.mimeApps.defaultApplications."text/html" or [ ]) == [ "zen.desktop" ];
          message = "pkgs/zen check: Home Manager default browser MIME type mismatch";
        }
        {
          assertion = builtins.stringLength config.programs.zen-browser.package.drvPath > 0;
          message = "pkgs/zen check: Home Manager package evaluation failed";
        }
      ];
    };
}
