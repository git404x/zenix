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
          assertion =
            (config.environment.sessionVariables.VCAM_MIC_SINK or "") == config.services.vcam.sinkName
            && config.security.polkit.enable
            && config.services.pipewire.enable;
          message = "pkgs/vcam check: missing vcam session env, polkit, or pipewire wiring";
        }
        {
          assertion = builtins.stringLength config.services.vcam.package.drvPath > 0;
          message = "pkgs/vcam check: package evaluation failed";
        }
      ];
    };
}
