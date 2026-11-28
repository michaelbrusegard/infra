let
  palette = import ../theme/_palette.nix;
  wallpaper = ../../../wallpapers/golden-gate.png;

  # The QML reads palette colours, tool paths and the session through a
  # generated Config singleton, so the same files serve the shell and greeter.
  mkShellDir =
    {
      pkgs,
      lib,
      user,
      host,
      session,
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
            pkgs.gnused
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
            readonly property string snowflake: ${str "${pkgs.plymouth-nixos-connect}/share/plymouth/themes/nixos-connect/2x/progress-80.png"}
            readonly property var session: ${builtins.toJSON session}
            readonly property string brightnessctl: ${str (lib.getExe pkgs.brightnessctl)}
            readonly property string systemdInhibit: ${str (lib.getExe' pkgs.systemd "systemd-inhibit")}
            readonly property string coreutils: ${str "${pkgs.coreutils}/bin"}
            readonly property string sysinfo: ${str sysinfo}
            readonly property string weather: ${str weather}
            readonly property string notifySend: ${str (lib.getExe pkgs.libnotify)}
            readonly property string systemctl: ${str (lib.getExe' pkgs.systemd "systemctl")}
            readonly property string gdbus: ${str (lib.getExe' pkgs.glib.bin "gdbus")}
        }
      '';
    in
    pkgs.runCommand "desktop-shell" { nativeBuildInputs = [ pkgs.qt6.qtshadertools ]; } ''
      cp -r ${./_qml} $out
      chmod -R u+w $out
      cp ${config} $out/Config.qml
      for shader in $out/shaders/*.frag; do
        qsb --qt6 -o "$shader.qsb" "$shader"
      done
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
      shellDir = mkShellDir {
        inherit pkgs lib;
        user = builtins.head users;
        host = config.networking.hostName;
        session = [
          (lib.getExe config.programs.uwsm.package)
          "start"
          "-e"
          "-D"
          "Hyprland"
          "hyprland.desktop"
        ];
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
          input = { kb_variant = "mac", repeat_rate = 65, repeat_delay = 150 },
          misc = {
            disable_hyprland_logo = true,
            disable_splash_rendering = true,
            disable_watchdog_warning = true,
          },
        })
        hl.on("hyprland.start", function()
          hl.exec_cmd([[${lib.getExe pkgs.quickshell} -p ${shellDir}/greeter.qml; ${hyprland}/bin/hyprctl dispatch 'hl.dsp.exit()']])
        end)
      '';
      greeter = pkgs.writeShellScript "desktop-shell-greeter" ''
        export XDG_CACHE_HOME=${cacheDir}
        export XDG_STATE_HOME=${cacheDir}/state
        exec ${hyprland}/bin/Hyprland --config ${greeterConfig}
      '';
    in
    {
      environment.systemPackages = [ pkgs.bibata-cursors ];

      security.polkit.enable = true;
      security.pam.services.desktop-shell = { };

      services.greetd = {
        enable = true;
        settings.default_session.command = toString greeter;
      };

      systemd.tmpfiles.settings.desktop-shell-greeter.${cacheDir}.d = {
        user = "greeter";
        group = "greeter";
        mode = "0750";
      };
    };

  flake.modules.homeManager.desktop-shell =
    {
      config,
      lib,
      pkgs,
      osConfig,
      ...
    }:
    let
      shellDir = mkShellDir {
        inherit pkgs lib;
        user = config.home.username;
        host = osConfig.networking.hostName;
        session = [ ];
      };
    in
    {
      home.packages = [ pkgs.quickshell ];

      # As the default config, `qs ipc call <target> <function>` reaches the
      # running shell without naming its path.
      xdg.configFile.quickshell.source = shellDir;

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

      # BlueZ needs an agent to pair; this one answers for devices that pair
      # without a code, which the quick settings panel can then connect.
      systemd.user.services.bluetooth-agent = lib.mkIf osConfig.hardware.bluetooth.enable {
        Unit = {
          Description = "Bluetooth pairing agent";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${lib.getExe' pkgs.bluez-tools "bt-agent"} --capability=NoInputNoOutput";
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
}
