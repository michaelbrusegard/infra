let
  palette = import ./theme/_palette.nix;
in
{
  flake.modules.homeManager.vicinae =
    {
      config,
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      inherit (palette) colors;

      # The desktop shell's look: true black, a faint white hairline and
      # selection as a faint white overlay. Vicinae replaces the alpha of its
      # fills, so a translucent colour would turn solid; a reference with an
      # opacity mixes the text into the black instead.
      overlay = opacity: {
        name = "colors.core.foreground";
        inherit opacity;
      };
      theme = "oled";
      themeFile = (pkgs.formats.toml { }).generate "${theme}.toml" {
        meta = {
          name = "OLED";
          description = "True black with Catppuccin ${palette.flavor} text, matching the desktop shell.";
          variant = "dark";
        };
        colors = {
          core = {
            background = "#000000";
            secondary_background = "colors.core.background";
            foreground = colors.text;
            border = overlay 0.08;
            accent = colors.${palette.accent};
            accent_foreground = "colors.core.background";
          };
          main_window = {
            border = "colors.core.border";
            # Transparent, so the window has the shell's single hairline.
            outer_border = "#00000000";
            footer.background = "colors.core.background";
          };
          accents = {
            inherit (colors)
              blue
              green
              red
              yellow
              ;
            magenta = colors.pink;
            orange = colors.peach;
            purple = colors.mauve;
            cyan = colors.teal;
          };
          text = {
            muted = colors.subtext0;
            placeholder = colors.overlay0;
            links.default = "colors.core.accent";
          };
          input = {
            background = overlay 0.06;
            border_focus = overlay 0.2;
          };
          list.item = {
            selection.background = overlay 0.12;
            hover.background = overlay 0.06;
          };
          grid.item = {
            background = overlay 0.06;
            selection.outline = overlay 0.55;
            hover.outline = overlay 0.2;
          };
          loading.bar = "colors.core.accent";
        };
      };

      # Dictation runs Parakeet locally. Vicinae counts a model as installed
      # when a file of its catalogue size sits in its models folder, so Nix
      # downloads the same file it would.
      dictationModel = {
        id = "parakeet-tdt-0.6b-v3-q8_0";
        file = pkgs.fetchurl {
          url = "https://huggingface.co/ggml-org/parakeet-GGUF/resolve/35156454d1a39de06863303dd209fd2bed6ee079/ggml-parakeet-tdt-0.6b-v3-q8_0.bin";
          sha256 = "4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e";
        };
      };

      # Commands left out of search: settings Nix owns, Vicinae's own project
      # and developer tools, things this setup lacks (its browser extension,
      # an overview, hibernation, the macOS menu bar), extension stores, and
      # AI Chat beside Quick AI.
      hidden =
        lib.genAttrs
          [
            "browser-extension"
            "developer"
            "font"
            "internal"
            "manage-shortcuts"
            "raycast-compat"
            "snippets"
            "theme"
          ]
          (_: {
            enabled = false;
          })
        //
          lib.mapAttrs
            (_: ids: {
              entrypoints = lib.genAttrs ids (_: {
                enabled = false;
              });
            })
            {
              core = [
                "report-bug"
                "join-discord-server"
                "sponsor"
                "forget-telemetry"
                "inspect-local-storage"
                "search-builtin-icons"
                "show-logs"
                "open-config-file"
                "open-default-config"
                "manage-fallback"
                "reload-scripts"
                "store"
                "search-menu-bar"
                "search-tray"
                "list-extensions"
                "oauth-token-store"
              ];
              system = [
                "set-default-terminal"
                "set-default-browser"
              ];
              wm = [ "toggle-overview" ];
              media = [
                "volume-up"
                "volume-down"
                "volume-100"
                "volume-75"
                "volume-50"
                "volume-25"
                "volume-0"
                "toggle-mute"
              ];
              power = [
                "hibernate"
                "soft-reboot"
                "sleep"
              ];
              calculator = [ "refresh-rates" ];
              ai = [
                "chat"
                "last-chat"
                "conversations"
              ];
            };

      # Vicinae rewrites settings.json from its own settings window, so these
      # go in as an override file it reads on top, and settings.json stays its.
      overrides = (pkgs.formats.json { }).generate "vicinae-overrides.json" {
        # Left on auto on Linux, Vicinae guesses the icon theme and can land on
        # the Bibata cursors. The Mac keeps its own app icons.
        theme = lib.genAttrs [ "light" "dark" ] (_: {
          name = theme;
          icon_theme = if isDarwin then "auto" else "Papirus-Dark";
        });
        font.normal.family = "Geist";
        # Opaque, unblurred and as round as the shell's panels, so the black
        # stays black.
        launcher_window = {
          opacity = 1;
          material = "none";
          rounding = 22;
          client_side_decorations = {
            enabled = true;
            border_width = 1;
          };
        };
        # Opened from its key; its settings are a launcher command.
        tray.enabled = false;
        telemetry.system_info = false;
        # Nix updates it, not Vicinae.
        updates.show_notice = false;
        # Spotlight gives Cmd+Space up in system.nix. Linux binds the key in
        # Hyprland, so Vicinae's own default there, Alt+Space, stays off.
        global_shortcuts.toggle = if isDarwin then "cmd+space" else "";

        # Chat and Quick AI go through the signed-in Claude Code and Codex
        # CLIs, so no API key has to live in Vicinae.
        providers = lib.foldl lib.recursiveUpdate hidden [
          {
            ai.preferences = {
              providers = {
                claude = {
                  type = "claude-code";
                  fields.executable = lib.getExe' config.programs.claude-code.finalPackage "claude";
                };
                codex = {
                  type = "codex";
                  fields.executable = lib.getExe' config.programs.codex.package "codex";
                };
              };
              defaultModel = "claude:sonnet";
            };
            dictation.preferences.model = "local:${dictationModel.id}";
          }
          # Vicinae reads "cmd" as the Cmd key and "super" as Control. On Linux
          # Hyprland holds these keys, so they appear in Keyboard Shortcuts.
          (lib.optionalAttrs isDarwin {
            clipboard.entrypoints.history.shortcut = "cmd+super+v";
            dictation.entrypoints.dictate.shortcut = "cmd+shift+space";
          })
        ];
      };

      # nixpkgs builds whisper-cpp on llama-cpp's ggml, and Parakeet trips an
      # assertion in ggml_view_3d on that ggml every time it loads a model.
      # Vicinae only uses whisper-cpp's whisper and parakeet libraries, so it
      # gets one built on the ggml whisper-cpp ships with.
      whisperWithOwnGgml = lib.makeOverridable (
        args:
        (pkgs.whisper-cpp.override args).overrideAttrs (old: {
          patches = lib.filter (patch: !(lib.hasInfix "llama-cpp" (patch.name or ""))) old.patches;
          propagatedBuildInputs = [ ];
          cmakeFlags =
            lib.filter (
              flag:
              !(
                lib.hasInfix "WHISPER_USE_SYSTEM_LLAMA" flag
                || lib.hasInfix "WHISPER_BUILD_EXAMPLES" flag
                || lib.hasInfix "WHISPER_BUILD_TESTS" flag
              )
            ) old.cmakeFlags
            ++ [
              (lib.cmakeBool "WHISPER_USE_SYSTEM_LLAMA" false)
              (lib.cmakeBool "WHISPER_BUILD_EXAMPLES" false)
              (lib.cmakeBool "WHISPER_BUILD_TESTS" false)
            ];
          doInstallCheck = false;
        })
      ) { };
      vicinaePackage = pkgs.vicinae.override { whisper-cpp = whisperWithOwnGgml; };

      vicinae = pkgs.symlinkJoin {
        inherit (vicinaePackage) name version meta;
        paths = [ vicinaePackage ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/vicinae --set VICINAE_OVERRIDES ${overrides}
        '';
      };
      app = "${pkgs.brewCasks.vicinae}/Applications/Vicinae.app";
    in
    {
      # Shortcuts the Keyboard Shortcuts command knows exactly, by app. An app
      # with none here is looked up by Claude when it is focused. Keys use the
      # physical names: Cmd, Ctrl, Option and Shift.
      options.local.shortcuts = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              class = lib.mkOption {
                type = lib.types.str;
                description = "Regex matched against the focused window's class.";
              };
              keys = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
              };
              command = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = ''
                  A program that prints the app's full list as JSON, objects with
                  keys, action and section, the keys in Linux names (Ctrl, Alt,
                  Super). Its output is kept until the app's version changes.
                '';
              };
            };
          }
        );
        default = { };
      };

      config = lib.mkMerge (
        [
          {
            home.file.".local/share/vicinae/models/${dictationModel.file.name}".source = dictationModel.file;
            home.file.".local/share/vicinae/themes/${theme}.toml".source = themeFile;
          }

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
