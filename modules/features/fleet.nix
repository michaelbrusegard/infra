{
  flake.modules.homeManager.fleet =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
      home = {
        packages = [ pkgs.fleet ];
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [ ".local/state/fleet" ];
      };

      # Not named fleet-refresh: `fleet start refresh` runs as that transient
      # unit, which could not start while a unit of that name is loaded.
      systemd.user = {
        services.fleet-status = {
          Unit.Description = "Check which machines are behind main";
          Service = {
            Type = "oneshot";
            ExecStart = "${lib.getExe pkgs.fleet} status --refresh";
            # 75 means another fleet run holds the lock; the next tick retries.
            SuccessExitStatus = 75;
          };
        };
        timers.fleet-status = {
          Unit.Description = "Check which machines are behind main";
          Timer = {
            OnStartupSec = "2min";
            OnUnitActiveSec = "30min";
          };
          Install.WantedBy = [ "timers.target" ];
        };
      };
    };

}
