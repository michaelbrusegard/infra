let
  palette = import ../theme/_palette.nix;
  windows = import ../theme/_windows.nix;
  wallpaper = ../../../wallpapers/golden-gate.png;

  # Screenshots, copying text or a QR code off the screen, and the recorder
  # the shell drives. Hyprland binds call it by name.
  mkCapture =
    pkgs:
    let
      # slurp has no config file. These flags give the region picker the
      # shell's look: the screen dims to black, and the selection is outlined
      # in the accent with its size in the shell's mono font.
      slurp = pkgs.writeShellScriptBin "slurp" ''
        exec ${pkgs.lib.getExe pkgs.slurp} \
          -b '#00000066' \
          -s '#00000000' \
          -c '${palette.colors.${palette.accent}}ff' \
          -B '#ffffff12' \
          -F 'GeistMono Nerd Font' \
          "$@"
      '';
    in
    pkgs.writeShellApplication {
      name = "screen-capture";
      runtimeInputs = with pkgs; [
        coreutils
        gnused
        grim
        slurp
        wayfreeze
        wf-recorder
        wl-clipboard
        zbar
        jq
        libnotify
        hyprland
        (tesseract.override {
          enableLanguages = [
            "eng"
            "nor"
          ];
        })
      ];
      text = builtins.readFile ./capture.sh;
    };

  # Events and tasks from the calendars vdirsyncer keeps in sync, birthdays
  # from its contacts, and the reminders the launcher creates there.
  mkAgenda =
    pkgs: calendars: contacts:
    let
      script = pkgs.writers.writePython3 "agenda" {
        libraries = with pkgs.python3Packages; [
          icalendar
          recurring-ical-events
        ];
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./agenda.py);
    in
    pkgs.writeShellScriptBin "agenda" ''
      PATH=${pkgs.coreutils}/bin AGENDA_BIRTHDAY_COLOR='${palette.colors.peach}' exec ${script} "${calendars}" "${contacts}" "$@"
    '';

  # BlueZ asks an agent before it pairs. The shell runs this one and shows
  # what it asks.
  mkBluetoothAgent =
    pkgs:
    pkgs.writers.writePython3 "bluetooth-agent" {
      libraries = [ pkgs.python3Packages.dbus-fast ];
      # The formatter's own line length and operator breaks.
      flakeIgnore = [
        "E501"
        "W503"
      ];
    } (builtins.readFile ./bluetooth-agent.py);

  mkPickFiles =
    pkgs:
    pkgs.writers.writePython3 "pick-files" {
      libraries = [ pkgs.python3Packages.dbus-fast ];
      flakeIgnore = [ "E501" ];
    } (builtins.readFile ./pick-files.py);

  mkShareClipboard =
    pkgs:
    pkgs.writeShellApplication {
      name = "share-clipboard";
      runtimeInputs = with pkgs; [
        coreutils
        gnugrep
        jq
        wl-clipboard
      ];
      text = builtins.readFile ./share-clipboard.sh;
    };

  # The QML reads palette colours, tool paths and the session through a
  # generated Config singleton, so the same files serve the shell and greeter.
  mkShellDir =
    {
      pkgs,
      lib,
      user,
      host,
      session,
      capture ? "",
      agenda ? "",
      bluetoothAgent ? "",
      share ? "",
      shareState ? "",
      fleet ? "",
      nvidiaSmi ? "",
      worldClocks ? [ ],
      chargeLimit ? 100,
      sleep ? "suspend",
      lidOutput ? "",
      bar ? {
        left = [ ];
        middle = [ ];
        right = [ ];
      },
    }:
    let
      str = value: builtins.toJSON "${value}";
      weather = pkgs.writeShellScript "weather" ''
        PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            pkgs.gawk
            pkgs.curl
            pkgs.jq
          ]
        }:${pkgs.geoclue2}/libexec/geoclue-2.0/demos
        ${builtins.readFile ./weather.sh}
      '';
      sysinfo = pkgs.writeShellScript "sysinfo" ''
        PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            pkgs.gawk
            pkgs.getconf
          ]
        }
        ${builtins.readFile ./sysinfo.sh}
      '';
      colors = palette.colors // {
        accent = palette.colors.${palette.accent};
      };
      config = pkgs.writeText "Config.qml" ''
        pragma Singleton

        import QtQuick
        import Quickshell

        Singleton {
        ${lib.concatStrings (
          lib.mapAttrsToList (name: hex: "    readonly property color ${name}: ${str hex}\n") colors
        )}
            readonly property string wallpaper: ${str wallpaper}
            readonly property string user: ${str user}
            readonly property string host: ${str host}
            readonly property string snowflake: ${str "${pkgs.plymouth-nixos-connect}/share/nixos-connect/2x/logo.png"}
            readonly property var session: ${builtins.toJSON session}
            readonly property int gap: ${toString windows.gaps.outer}
            readonly property var bar: ${builtins.toJSON bar}
            readonly property string brightnessctl: ${str (lib.getExe pkgs.brightnessctl)}
            readonly property string systemdInhibit: ${str (lib.getExe' pkgs.systemd "systemd-inhibit")}
            readonly property string coreutils: ${str "${pkgs.coreutils}/bin"}
            readonly property string sysinfo: ${str sysinfo}
            readonly property string weather: ${str weather}
            readonly property string notifySend: ${str (lib.getExe pkgs.libnotify)}
            readonly property string systemctl: ${str (lib.getExe' pkgs.systemd "systemctl")}
            readonly property string gdbus: ${str (lib.getExe' pkgs.glib.bin "gdbus")}
            readonly property string capture: ${str capture}
            readonly property string agenda: ${str agenda}
            readonly property string bluetoothAgent: ${str bluetoothAgent}
            readonly property string share: ${str share}
            readonly property string shareState: ${str shareState}
            readonly property string shareFiles: ${str (mkPickFiles pkgs)}
            readonly property string shareClipboard: ${str (lib.getExe (mkShareClipboard pkgs))}
            readonly property string wlCopy: ${str (lib.getExe' pkgs.wl-clipboard "wl-copy")}
            readonly property string fleet: ${str fleet}
            readonly property string nvidiaSmi: ${str nvidiaSmi}
            readonly property var worldClocks: ${builtins.toJSON worldClocks}
            readonly property int chargeLimit: ${toString chargeLimit}
            readonly property string sleep: ${str sleep}
            readonly property string lidOutput: ${str lidOutput}
        }
      '';
    in
    pkgs.runCommand "desktop-shell" { } ''
      cp -r ${./_qml} $out
      chmod -R u+w $out
      cp ${config} $out/Config.qml
    '';
in
{
  flake.modules.nixos.desktop-shell =
    {
      config,
      lib,
      pkgs,
      users,
      ...
    }:
    let
      hyprland = config.programs.hyprland.package;
      systemdCat = lib.getExe' config.systemd.package "systemd-cat";

      # greetd puts tty1 in text mode and hands it to the greeter and to the
      # session as their output, so the console shows until the compositor
      # draws. Their output goes to the journal to keep it empty.
      session = pkgs.writeShellScript "hyprland-session" ''
        exec ${systemdCat} --identifier=uwsm ${lib.getExe config.programs.uwsm.package} start -e -D Hyprland hyprland.desktop
      '';
      shellDir = mkShellDir {
        inherit pkgs lib;
        user = builtins.head users;
        host = config.networking.hostName;
        session = [ (toString session) ];
      };
      cacheDir = "/var/cache/desktop-shell-greeter";

      # Hyprland only hosts the greeter, so it exits once Quickshell has handed
      # the login to greetd.
      greeterConfig = pkgs.writeText "greeter.lua" ''
        hl.env("XCURSOR_THEME", "Bibata-Modern-Classic")
        hl.env("XCURSOR_SIZE", "24")
        ${lib.concatMapStrings (
          m: "hl.monitor(${lib.generators.toLua { } m})\n"
        ) config.local.hyprland.monitors}
        hl.config({
          ecosystem = { no_update_news = true, no_donation_nag = true },
          animations = { enabled = false },
          -- No X clients here, and PipeWire's bell module crashes when the
          -- greeter's Xwayland goes away at login.
          xwayland = { enabled = false },
          input = { kb_variant = "mac", repeat_rate = 65, repeat_delay = 150 },
          misc = {
            disable_hyprland_logo = true,
            disable_splash_rendering = true,
            disable_watchdog_warning = true,
            mouse_move_enables_dpms = true,
            key_press_enables_dpms = true,
          },
        })
        hl.on("hyprland.start", function()
          hl.exec_cmd([[${lib.getExe pkgs.quickshell} -p ${shellDir}/greeter.qml; ${hyprland}/bin/hyprctl dispatch 'hl.dsp.exit()']])
        end)
      '';
      # The cursor stays hidden on tty1 for the session that follows as well.
      greeter = pkgs.writeShellScript "desktop-shell-greeter" ''
        printf '\e[?25l'
        export XDG_CACHE_HOME=${cacheDir}
        export XDG_STATE_HOME=${cacheDir}/state
        exec ${systemdCat} --identifier=desktop-shell-greeter ${hyprland}/bin/Hyprland --config ${greeterConfig}
      '';
    in
    {
      # The charge the battery is held at, which the bar shows as full.
      options.local.battery.chargeLimit = lib.mkOption {
        type = lib.types.ints.between 1 100;
        default = 100;
      };

      config = {
        environment.systemPackages = [ pkgs.bibata-cursors ];

        security.polkit.enable = true;
        security.pam.services.desktop-shell = { };

        services.greetd = {
          enable = true;
          settings.default_session.command = toString greeter;
        };
        # Type=idle holds the greeter back until the boot jobs finish, up to
        # five seconds after Plymouth has left the console on screen.
        systemd.services.greetd.serviceConfig.Type = lib.mkForce "simple";

        systemd.tmpfiles.settings.desktop-shell-greeter.${cacheDir}.d = {
          user = "greeter";
          group = "greeter";
          mode = "0750";
        };
      };
    };

  flake.modules.homeManager.desktop-shell =
    {
      config,
      lib,
      pkgs,
      osConfig,
      homePersistenceRoot ? null,
      ...
    }:
    let
      stateDir = ".local/state/desktop-shell";
      capture = mkCapture pkgs;
      agenda = mkAgenda pkgs config.accounts.calendar.basePath config.accounts.contact.basePath;
      shellDir = mkShellDir {
        inherit pkgs lib;
        user = config.home.username;
        host = osConfig.networking.hostName;
        session = [ ];
        capture = lib.getExe capture;
        agenda = lib.getExe agenda;
        bluetoothAgent = lib.optionalString osConfig.hardware.bluetooth.enable (mkBluetoothAgent pkgs);
        share = lib.getExe pkgs.omarchy-nearby-helper;
        shareState = "${config.home.homeDirectory}/${stateDir}";
        fleet = lib.optionalString config.local.fleet.enable (lib.getExe pkgs.fleet);
        inherit (config.local.desktopShell) bar worldClocks;
        chargeLimit = osConfig.local.battery.chargeLimit or 100;
        # A host that sets a hibernate delay sleeps that way everywhere.
        sleep =
          if osConfig.systemd.sleep.settings.Sleep ? HibernateDelaySec then
            "suspend-then-hibernate"
          else
            "suspend";
        lidOutput = osConfig.local.hyprland.lidSwitch.output or "";
        nvidiaSmi = lib.optionalString osConfig.hardware.nvidia.enabled (
          lib.getExe' osConfig.hardware.nvidia.package.bin "nvidia-smi"
        );
      };

      qs = cmd: "${lib.getExe pkgs.quickshell} ipc call ${cmd}";

      # Copies the hex of the colour under the pointer and says so in a
      # notification. Hyprland binds call it by name.
      pickColour = pkgs.writeShellApplication {
        name = "pick-colour";
        runtimeInputs = with pkgs; [
          hyprpicker
          wl-clipboard
          libnotify
        ];
        text = "exec hyprpicker --autocopy --notify";
      };

      shortcuts = pkgs.writeShellApplication {
        name = "keyboard-shortcuts";
        runtimeInputs = [
          pkgs.jq
          pkgs.gnused
          pkgs.hyprland
          config.programs.vicinae.package
        ];
        text = ''
          set -- ${pkgs.writeText "shortcuts.json" (builtins.toJSON config.local.shortcuts)}
          ${builtins.readFile ./shortcuts.sh}
        '';
      };

      # Launcher commands: each is a script Vicinae lists by its title.
      command =
        {
          title,
          run,
          description,
          arguments ? [ ],
          keywords ? [ ],
        }:
        lib.concatLines (
          [
            "#!${pkgs.bash}/bin/bash"
            "# @vicinae.schemaVersion 1"
            "# @vicinae.title ${title}"
            "# @vicinae.mode silent"
            "# @vicinae.description ${description}"
          ]
          ++ lib.optional (keywords != [ ]) "# @vicinae.keywords ${builtins.toJSON keywords}"
          ++ lib.imap1 (i: a: "# @vicinae.argument${toString i} ${builtins.toJSON a}") arguments
          ++ [ run ]
        );
      commands = {
        keyboard-shortcuts = {
          title = "Keyboard Shortcuts";
          description = "Search the shortcuts of the desktop and every app";
          keywords = [
            "keys"
            "keybinds"
            "cheatsheet"
          ];
          run = "exec ${lib.getExe shortcuts}";
        };
        timer = {
          title = "Timer";
          description = "Count down in the island, for example 25m, 1h30m or 90s";
          arguments = [
            {
              type = "text";
              placeholder = "25m";
            }
            {
              type = "text";
              placeholder = "label";
              optional = true;
            }
          ];
          run = ''exec ${qs "timer start"} "$1" "''${2:-}"'';
        };
        cancel-timer = {
          title = "Cancel Timer";
          description = "Stop the running timer";
          run = "exec ${qs "timer cancel"}";
        };
        remind = {
          title = "Remind Me";
          description = "Add a reminder to the tasks on the mail server, for example 15:00, tomorrow 9:00 or 20m";
          keywords = [
            "reminder"
            "task"
            "todo"
          ];
          arguments = [
            {
              type = "text";
              placeholder = "when";
            }
            {
              type = "text";
              placeholder = "what";
            }
          ];
          run = ''
            if when=$(${lib.getExe agenda} remind "$1" "$2" 2>&1); then
              ${qs "agenda refresh"}
              ${lib.getExe pkgs.libnotify} -a Reminders "Reminder set" "$2 · $when"
              ${lib.getExe' pkgs.systemd "systemctl"} --user start --no-block vdirsyncer.service
            else
              ${lib.getExe pkgs.libnotify} -a Reminders "Could not set the reminder" "$when"
            fi
          '';
        };
        new-event = {
          title = "New Event";
          description = "Add an event to the Personal calendar, for example fri 18:00, tomorrow 9:30 or 5 dec for all day";
          keywords = [
            "calendar"
            "event"
            "meeting"
          ];
          arguments = [
            {
              type = "text";
              placeholder = "when";
            }
            {
              type = "text";
              placeholder = "what";
            }
            {
              type = "text";
              placeholder = "1h";
              optional = true;
            }
          ];
          run = ''
            if when=$(${lib.getExe agenda} add "$1" "$2" "''${3:-}" 2>&1); then
              ${qs "agenda refresh"}
              ${lib.getExe pkgs.libnotify} -a Calendar "Event added" "$2 · $when"
              ${lib.getExe' pkgs.systemd "systemctl"} --user start --no-block vdirsyncer.service
            else
              ${lib.getExe pkgs.libnotify} -a Calendar "Could not add the event" "$when"
            fi
          '';
        };
        pick-colour = {
          title = "Pick Colour";
          description = "Copy the colour under the pointer";
          keywords = [
            "color picker"
            "eyedropper"
            "hex"
          ];
          run = "exec ${lib.getExe pickColour}";
        };
        record-with-audio = {
          title = "Record Screen with Audio";
          description = "Record an area or a screen with the sound that is playing";
          keywords = [ "screen recording" ];
          run = "exec ${qs "recorder startWithAudio"}";
        };
        do-not-disturb = {
          title = "Toggle Do Not Disturb";
          description = "Hold notifications in the bar";
          keywords = [ "dnd" ];
          run = "exec ${qs "notifications toggleDnd"}";
        };
        keep-awake = {
          title = "Toggle Keep Awake";
          description = "Stop the screen from locking and the machine from sleeping";
          keywords = [
            "caffeine"
            "inhibit"
          ];
          run = "exec ${qs "session toggleKeepAwake"}";
        };
        wifi = {
          title = "Toggle Wi-Fi";
          description = "Turn Wi-Fi on or off";
          keywords = [ "wireless" ];
          run = "exec ${qs "network toggleWifi"}";
        };
        bluetooth = {
          title = "Toggle Bluetooth";
          description = "Turn Bluetooth on or off";
          run = "exec ${qs "network toggleBluetooth"}";
        };
      }
      //
        lib.mapAttrs'
          (profile: label: {
            name = "power-${profile}";
            value = {
              title = "Power Profile: ${label}";
              description = "Switch the power profile to ${lib.toLower label}";
              keywords = [ "battery" ];
              run = "exec ${qs "session setPowerProfile ${profile}"}";
            };
          })
          {
            saver = "Power Saver";
            balanced = "Balanced";
            performance = "Performance";
          };
      item = lib.types.enum [
        "workspaces"
        "app"
        "clock"
        "event"
        "media"
        "notifications"
        "timer"
        "recording"
        "resources"
        "weather"
        "updates"
        "tray"
        "share"
        "wifi"
        "bluetooth"
        "sound"
        "display"
        "power"
      ];
      region =
        default:
        lib.mkOption {
          type = lib.types.listOf item;
          inherit default;
        };
    in
    {
      # Which island each bar item sits in, in order. `tray` stands for every
      # tray icon, each its own item.
      # Cities the clock's card always shows the time in.
      options.local.desktopShell.worldClocks = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              zone = lib.mkOption { type = lib.types.str; };
            };
          }
        );
        default = [
          {
            name = "San Francisco";
            zone = "America/Los_Angeles";
          }
          {
            name = "Oslo";
            zone = "Europe/Oslo";
          }
        ];
      };

      options.local.desktopShell.bar = {
        left = region [
          "workspaces"
          "app"
        ];
        middle = region [
          "media"
          "recording"
          "clock"
          "event"
          "timer"
          "notifications"
        ];
        right = region [
          "resources"
          "weather"
          "updates"
          "tray"
          "share"
          "wifi"
          "bluetooth"
          "sound"
          "display"
          "power"
        ];
      };

      config = {
        # The bar's keys once an island is open, beside the app lists.
        local.shortcuts.bar = {
          name = "Bar";
          class = "^$";
          keys = {
            "Left / Right" = "Move to the next item in the bar";
            "Up / Down" = "Move between the controls of an island";
            "Space / Return" = "Press the focused control";
            "Left / Right on a slider" = "Change the level";
            "Arrows in the calendar" = "Move the picked day";
            "Esc" = "Close the island";
          };
        };

        home = {
          packages = [
            pkgs.quickshell
            capture
            pickColour
            agenda
            shortcuts
          ];
        }
        // lib.optionalAttrs (homePersistenceRoot != null) {
          # Whether sharing is on, and the key other devices know this one by.
          persistence.${homePersistenceRoot}.directories = [ stateDir ];
        };

        xdg.dataFile = lib.mapAttrs' (name: c: {
          name = "vicinae/scripts/${name}.sh";
          value.text = command c;
        }) commands;

        # As the default config, `qs ipc call <target> <function>` reaches the
        # running shell without naming its path.
        xdg.configFile.quickshell.source = shellDir;

        # Hyprland's dialogs (app not responding, permissions) and its screen
        # share picker draw with hyprtoolkit, so they take the shell's look
        # from Theme.qml. The line is the shell's 8% white hairline, made
        # opaque because hyprtoolkit draws on black.
        xdg.configFile."hypr/hyprtoolkit.conf".text =
          let
            rgb = hex: "rgb(${lib.removePrefix "#" hex})";
            text = rgb palette.colors.text;
            accent = rgb palette.colors.${palette.accent};
          in
          ''
            background = rgb(000000)
            base = rgb(0c0c0f)
            alternate_base = rgb(141414)
            text = ${text}
            bright_text = ${text}
            link_text = ${accent}
            accent = ${accent}
            accent_secondary = ${accent}
            rounding_large = 22
            rounding_small = 12
            font_family = Geist
            font_family_monospace = GeistMono Nerd Font
            icon_theme = Papirus-Dark
          '';

        # The same windows get the shell's panel corners and hairline in place
        # of the lavender window border.
        wayland.windowManager.hyprland.settings.window_rule = [
          {
            match.class = "^(hyprland-dialog|hyprland-share-picker)$";
            rounding = 22;
            border_color = "rgba(ffffff14) rgba(ffffff14)";
          }
        ];

        systemd.user.services.desktop-shell = {
          Unit = {
            Description = "Desktop shell";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
            X-Restart-Triggers = [ "${shellDir}" ];
          };
          Service = {
            ExecStart = lib.getExe pkgs.quickshell;
            Restart = "on-failure";
            RestartSec = 1;
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
