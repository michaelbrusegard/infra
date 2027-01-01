{
  flake.modules.homeManager.launchd =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      # Open the copy at a path that survives upgrades: opening the store path
      # starts a second instance whenever a switch reloads the agent with a new
      # version, because the running one lives at the old path.
      openApp = name: {
        enable = true;
        config = {
          ProgramArguments = [
            "/usr/bin/open"
            "${config.home.homeDirectory}/${config.targets.darwin.copyApps.directory}/${name}.app"
          ];
          RunAtLoad = true;
          LimitLoadToSessionType = "Aqua";
        };
      };

      # Homebrew casks live in /Applications.
      openInstalledApp = name: {
        enable = true;
        config = {
          ProgramArguments = [
            "/usr/bin/open"
            "-a"
            name
          ];
          RunAtLoad = true;
          LimitLoadToSessionType = "Aqua";
        };
      };
    in
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      launchd.agents = {
        rustdesk = openApp "RustDesk";
        linearmouse = openApp "LinearMouse";
        stats = openApp "Stats";
        opencloud = openApp "OpenCloud";

        netbird-ui = openInstalledApp "Netbird UI";
        keepresso = openInstalledApp "Keepresso";
      };
    };
}
