{ system, ... }:
{
  nixos =
    { config, lib, ... }:
    {
      services.gamerun = {
        enable = true;
        smu = lib.mkIf (system == "x86_64-linux") "ryzen";
        hooks = true;
        gamescope.enable = true;
      };
      assertions = [
        {
          assertion = builtins.stringLength config.environment.etc."gamerun/profiles.json".text > 2;
          message = "pkgs/gamerun check: missing /etc/gamerun/profiles.json";
        }
        {
          assertion = builtins.stringLength config.services.gamerun.package.drvPath > 0;
          message = "pkgs/gamerun check: package evaluation failed";
        }
        {
          assertion =
            system != "x86_64-linux" || (config.users.groups ? gamemode && config.security.wrappers ? ryzenadj);
          message = "pkgs/gamerun check: missing gamemode group or ryzenadj wrapper on x86_64-linux";
        }
      ];
    };
}
