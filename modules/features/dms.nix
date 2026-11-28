{ inputs, ... }: {
  flake.modules.homeManager.dms =
    {
      pkgs,
      lib,
      config,
      homePersistenceRoot ? null,
      ...
    }:
    let
      dmsConfig = "${config.home.homeDirectory}/Projects/infra/config/dms";
      wallpaper = ../../wallpapers/golden-gate.png;
      # Only seed the default wallpaper; a wallpaper picked in DMS should survive
      # restarts, so leave it alone unless it is unset or no longer exists.
      setDefaultWallpaper = lib.getExe (
        pkgs.writeShellApplication {
          name = "dms-set-default-wallpaper";
          runtimeInputs = [
            pkgs.dms-shell
            pkgs.jq
          ];
          text = ''
            session="''${XDG_STATE_HOME:-$HOME/.local/state}/dms/session.json"
            current=$(jq -r '.wallpaperPath // ""' "$session" 2>/dev/null || true)
            if [ -z "$current" ] || [ ! -e "$current" ]; then
              dms ipc wallpaper set ${wallpaper}
            fi
          '';
        }
      );
    in
    {
      imports = [
        inputs.dsearch.homeModules.default
      ];

      programs.dsearch.enable = true;

      home = {
        sessionVariables = {
          ELECTRON_OZONE_PLATFORM_HINT = "auto";
          # Send GTK 3/4 file dialogs through the portal, i.e. Dux Files.
          GTK_USE_PORTAL = "1";
          GDK_DEBUG = "portals";
        };
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [
          ".local/state/dms"
          ".cache/dms"
        ];
      };

      xdg.configFile = {
        "dms".source = config.lib.file.mkOutOfStoreSymlink dmsConfig;
      };

      systemd.user.services.dms-wallpaper = {
        Unit = {
          PartOf = [ "dms.service" ];
          After = [ "dms.service" ];
          Requisite = [ "dms.service" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = setDefaultWallpaper;
        };
        Install.WantedBy = [ "dms.service" ];
      };
    };
}
