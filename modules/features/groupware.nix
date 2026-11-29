{
  flake.modules.homeManager.groupware =
    {
      config,
      lib,
      pkgs,
      osConfig,
      homePersistenceRoot ? null,
      ...
    }:
    let

      # vdirsyncer finds the CalDAV and CardDAV homes through .well-known.
      davUrl = "https://mail.asgard.michaelbrusegard.com/";
      davUser = "michaelbrusegard@michaelbrusegard.com";
      davPasswordCommand = [
        "${pkgs.coreutils}/bin/cat"
        config.secrets.mail.davAppPasswordFile
      ];
    in
    {
      config = {
        home = lib.optionalAttrs (homePersistenceRoot != null) {
          persistence.${homePersistenceRoot}.directories = [
            ".local/share/calendars"
            ".local/share/contacts"
            ".local/share/khal"
            ".local/share/vdirsyncer"
          ];
        };

        programs.vdirsyncer = {
          enable = true;
          package = pkgs.vdirsyncer;
        };

        services.vdirsyncer = {
          enable = true;
          package = pkgs.vdirsyncer;
          frequency = "*:0/10";
        };

        # A calendar added on the server makes discover ask whether to create
        # it here, which a service cannot answer. Only the server's
        # collections are synced, so yes only ever creates local folders.
        systemd.user.services.vdirsyncer.Service.ExecStartPre = toString (
          pkgs.writeShellScript "vdirsyncer-discover" ''
            ${lib.getExe' pkgs.coreutils "yes"} | ${lib.getExe pkgs.vdirsyncer} discover
          ''
        );

        programs.khal = {
          enable = true;
          # With an automatic time zone there is none to pin, and khal follows
          # the system's.
          locale = {
            firstweekday = 0;
            weeknumbers = "left";
          }
          // lib.optionalAttrs (osConfig.time.timeZone != null) {
            default_timezone = osConfig.time.timeZone;
            local_timezone = osConfig.time.timeZone;
          };
        };

        programs.khard = {
          enable = true;
          settings = {
            general = {
              default_action = "list";
            };
          };
        };

        accounts.calendar = {
          basePath = ".local/share/calendars";
          accounts.asgard = {
            primary = true;
            # The server's own calendar; the holiday ones are only read.
            primaryCollection = "Personal";
            remote = {
              type = "caldav";
              url = davUrl;
              userName = davUser;
              passwordCommand = davPasswordCommand;
            };
            vdirsyncer = {
              enable = true;
              collections = [ "from a" ];
              conflictResolution = "remote wins";
              metadata = [
                "color"
                "displayname"
              ];
            };
            khal = {
              enable = true;
              type = "discover";
            };
          };
        };

        accounts.contact = {
          basePath = ".local/share/contacts";
          accounts.asgard = {
            remote = {
              type = "carddav";
              url = davUrl;
              userName = davUser;
              passwordCommand = davPasswordCommand;
            };
            vdirsyncer = {
              enable = true;
              collections = [ "from a" ];
              conflictResolution = "remote wins";
              metadata = [ "displayname" ];
            };
            khard = {
              enable = true;
              type = "discover";
            };
          };
        };
      };
    };
}
