let
  palette = import ./theme/_palette.nix;
in
{
  flake.modules.homeManager.vicinae =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      # Vicinae ships Catppuccin's themes, named after the file.
      theme = "catppuccin-${palette.flavor}";

      # Vicinae rewrites settings.json from its own settings window, so these
      # go in as an override file it reads on top, and settings.json stays its.
      overrides = (pkgs.formats.json { }).generate "vicinae-overrides.json" {
        # Left on auto, Vicinae guesses the icon theme and can land on the
        # Bibata cursors.
        theme = lib.genAttrs [ "light" "dark" ] (_: {
          name = theme;
          icon_theme = "Papirus-Dark";
        });
        font.normal.family = "Geist";
        telemetry.system_info = false;
        # Nix updates it, not Vicinae.
        updates.show_notice = false;
        # Spotlight gives Cmd+Space up in system.nix. Linux binds the key in
        # Hyprland, so Vicinae's own default there, Alt+Space, stays off.
        global_shortcuts.toggle = if isDarwin then "cmd+space" else "";
      };

      vicinae = pkgs.symlinkJoin {
        inherit (pkgs.vicinae) name version meta;
        paths = [ pkgs.vicinae ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/vicinae --set VICINAE_OVERRIDES ${overrides}
        '';
      };
      app = "${pkgs.brewCasks.vicinae}/Applications/Vicinae.app";
    in
    {
      # Each app's own shortcuts, for the Keyboard Shortcuts command. Keys use
      # the physical names: Cmd, Ctrl, Option and Shift.
      options.local.shortcuts = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              class = lib.mkOption {
                type = lib.types.str;
                description = "Regex matched against the focused window's class.";
              };
              keys = lib.mkOption { type = lib.types.attrsOf lib.types.str; };
            };
          }
        );
        default = { };
      };

      config = lib.mkMerge (
        [
          (lib.mkIf (!isDarwin) {
            # The clipboard history only records while the server runs.
            programs.vicinae = {
              enable = true;
              package = vicinae;
              systemd.enable = true;
            };

            # The welcome window only sets up what Nix already has. Vicinae
            # writes this file when the window is finished, hence the force.
            xdg.stateFile."vicinae/onboarding.json" = {
              text = builtins.toJSON { version = 1; };
              force = true;
            };
          })

          (lib.mkIf isDarwin {
            home.packages = [ pkgs.brewCasks.vicinae ];

            # Started from its binary rather than open(1) so the server gets the
            # overrides, and kept alive like the Linux service.
            launchd.agents.vicinae = {
              enable = true;
              config = {
                ProgramArguments = [ "${app}/Contents/MacOS/Vicinae" ];
                EnvironmentVariables.VICINAE_OVERRIDES = "${overrides}";
                RunAtLoad = true;
                KeepAlive = true;
                ProcessType = "Interactive";
                LimitLoadToSessionType = "Aqua";
              };
            };
          })
        ]
        ++ lib.optional (homePersistenceRoot != null) {
          home.persistence.${homePersistenceRoot}.directories = [
            ".config/vicinae"
            # Clipboard history, frecency and installed extensions.
            ".local/share/vicinae"
            # Window position, news already seen and the welcome window's state.
            ".local/state/vicinae"
          ];
        }
      );
    };
}
