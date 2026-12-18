{
  flake.modules.homeManager.music-lighting =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      log = "${config.home.homeDirectory}/Library/Logs/music-lighting.log";
    in
    lib.mkMerge [
      { home.packages = [ pkgs.music-lighting ]; }

      (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        launchd.agents.music-lighting = {
          enable = true;
          config = {
            ProgramArguments = [ (lib.getExe pkgs.music-lighting) ];
            EnvironmentVariables.PYTHONUNBUFFERED = "1";
            RunAtLoad = true;
            KeepAlive = true;
            # A background process type would delay the frames.
            ProcessType = "Interactive";
            LimitLoadToSessionType = "Aqua";
            StandardOutPath = log;
            StandardErrorPath = log;
          };
        };
      })

      (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        # The keyboards' hidraw ACLs follow the active seat session, so the
        # helper lives and dies with the graphical one.
        systemd.user.services.music-lighting = {
          Unit = {
            Description = "Light the keyboards to the playing music";
            PartOf = [ "graphical-session.target" ];
            After = [
              "graphical-session.target"
              "pipewire.service"
            ];
          };
          Service = {
            ExecStart = lib.getExe pkgs.music-lighting;
            Environment = [ "PYTHONUNBUFFERED=1" ];
            Restart = "always";
            RestartSec = 5;
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      })
    ];
}
