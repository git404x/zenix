{
  nixos =
    { config, ... }:
    {
      services.vcam = {
        enable = true;
        hardwareControl.enable = true;
      };
      assertions = [
        {
          assertion = config.systemd.user.services ? vcam;
          message = "pkgs/vcam check: missing systemd.user.services.vcam";
        }
        {
          assertion = builtins.stringLength config.services.vcam.package.drvPath > 0;
          message = "pkgs/vcam check: package evaluation failed";
        }
      ];
    };
}
