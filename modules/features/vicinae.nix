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
      overrides = (pkgs.formats.json { }).generate "vicinae-overrides.json" (
        {
          theme = lib.genAttrs [ "light" "dark" ] (_: {
            name = theme;
          });
          telemetry.system_info = false;
          # Nix updates it, not Vicinae.
          updates.show_notice = false;
        }
        // lib.optionalAttrs isDarwin {
          # Spotlight gives Cmd+Space up in system.nix. Linux binds it in Hyprland.
          global_shortcuts.toggle = "cmd+space";
        }
      );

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
          ];
        }
      );
    };
}
