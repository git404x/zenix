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
    { config, lib, ... }:
    {
      programs.zen-browser = sharedCfg;
      assertions = [
        {
          assertion = lib.any (
            p: (p.pname or "") == "zen-browser" && p.drvPath != config.programs.zen-browser.package.drvPath
          ) config.environment.systemPackages;
          message = "pkgs/zen check: NixOS package was not policy-wrapped";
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
