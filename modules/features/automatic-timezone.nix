{
  flake.modules.nixos.automatic-timezone =
    {
      lib,
      options,
      pkgs,
      ...
    }:
    let
      dir = "/var/lib/automatic-timezone";
      timedatectl = lib.getExe' pkgs.systemd "timedatectl";
    in
    lib.mkMerge [
      {
        services.automatic-timezoned.enable = true;

        # The zone follows the location, and /etc/localtime sits on the wiped
        # root where timedated replaces it, so it cannot be a bind mount. The
        # last zone is kept instead and put back early in boot, so the clock is
        # right before the machine is located again.
        systemd.services.restore-timezone = {
          description = "Restore the last time zone";
          wantedBy = [ "multi-user.target" ];
          after = [ "local-fs.target" ];
          before = [
            "automatic-timezoned.service"
            "display-manager.service"
          ];
          serviceConfig.Type = "oneshot";
          script = ''
            zone=$(cat ${dir}/zone 2>/dev/null || true)
            if [ -n "$zone" ] && [ -e "/etc/zoneinfo/$zone" ]; then
              ln -sfn "/etc/zoneinfo/$zone" /etc/localtime
            fi
          '';
        };

        # timedated swaps the symlink in with a rename, which a watch on
        # /etc/localtime itself never sees, so the folder is watched.
        systemd.paths.save-timezone = {
          wantedBy = [ "multi-user.target" ];
          pathConfig.PathChanged = "/etc";
        };
        systemd.services.save-timezone = {
          description = "Remember the time zone";
          # Anything written to /etc starts it, and a burst such as a switch
          # must not hit the start limit, which would stop the watch for good.
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig.Type = "oneshot";
          script = ''
            zone=$(${timedatectl} show --property=Timezone --value)
            if [ -n "$zone" ] && [ "$zone" != "$(cat ${dir}/zone 2>/dev/null)" ]; then
              mkdir -p ${dir}
              printf '%s\n' "$zone" > ${dir}/zone
            fi
          '';
        };
      }
      (lib.optionalAttrs (options.environment ? persistence) {
        environment.persistence."/persistent".directories = [ dir ];
      })
    ];
}
