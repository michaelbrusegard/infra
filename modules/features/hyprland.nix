{
  flake.modules.nixos.hyprland =
    {
      lib,
      pkgs,
      ...
    }:
    {
      options.local.hyprland = {
        monitors = lib.mkOption {
          type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
          default = [ ];
        };

        lidSwitch = lib.mkOption {
          type = lib.types.nullOr (
            lib.types.submodule {
              options = {
                name = lib.mkOption {
                  type = lib.types.str;
                  default = "Lid Switch";
                };
                output = lib.mkOption {
                  type = lib.types.str;
                };
              };
            }
          );
          default = null;
        };
      };

      config = {
        services.udev.packages = [
          (pkgs.writeTextDir "lib/udev/rules.d/70-wooting-60he-v2-gaming.rules" (
            lib.readFile ../../keyboards/wooting-60he-v2/host/70-gaming.rules
          ))
        ];

        programs.hyprland = {
          enable = true;
          withUWSM = true;
          package = pkgs.hyprland.overrideAttrs (old: {
            postInstall = (old.postInstall or "") + ''
              substituteInPlace $out/share/wayland-sessions/hyprland.desktop \
                --replace-fail "[Desktop Entry]" "[Desktop Entry]
              NoDisplay=true"
              substituteInPlace $out/share/wayland-sessions/hyprland-uwsm.desktop \
                --replace-fail "Name=Hyprland (uwsm-managed)" "Name=Hyprland"
            '';
          });
        };
      };
    };

  flake.modules.homeManager.hyprland =
    {
      config,
      pkgs,
      lib,
      osConfig,
      homePersistenceRoot ? null,
      ...
    }:
    let
      inherit (lib.generators) mkLuaInline;
      inherit ((import ./theme/_palette.nix)) colors;
      windows = import ./theme/_windows.nix;
      hex = name: "0xff${lib.removePrefix "#" colors.${name}}";

      newTerminal = "${lib.getExe pkgs.ghostty} +new-window";
      nc = lib.getExe pkgs.netcat-openbsd;
      kanataPort = toString osConfig.services.kanata.keyboards.default.port;
      wootingGaming = lib.getExe (
        pkgs.writeShellApplication {
          name = "wooting-60he-v2-gaming";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.gnugrep
          ];
          text = lib.readFile ../../keyboards/wooting-60he-v2/host/gaming.sh;
        }
      );
      systemctl = lib.getExe' pkgs.systemd "systemctl";
      exec = cmd: mkLuaInline ''hl.dsp.exec_cmd("${cmd}")'';
      execRaw = cmd: mkLuaInline "hl.dsp.exec_cmd([[${cmd}]])";
      movefocus = dir: mkLuaInline ''hl.dsp.focus({ direction = "${dir}" })'';
      movewindow = dir: mkLuaInline ''hl.dsp.window.move({ direction = "${dir}" })'';
      focusWorkspace = n: mkLuaInline "hl.dsp.focus({ workspace = ${toString n} })";
      moveToWorkspace =
        n: mkLuaInline "hl.dsp.window.move({ workspace = ${toString n}, follow = false })";
      togglefloating = mkLuaInline ''hl.dsp.window.float({ action = "toggle" })'';
      fullscreenToggle = mkLuaInline ''hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })'';
      # Toggles whether the focused window (RustDesk) can capture Hyprland binds.
      toggleShortcutsInhibit = mkLuaInline ''hl.dsp.window.set_prop({ prop = "no_shortcuts_inhibit", value = "toggle" })'';
      global = action: mkLuaInline ''hl.dsp.global("${action}")'';
      closewindow = mkLuaInline "hl.dsp.window.close()";
      killwindow = mkLuaInline "hl.dsp.window.kill()";
      drag = mkLuaInline "hl.dsp.window.drag()";
      resizeMouse = mkLuaInline "hl.dsp.window.resize()";

      # The description is what the Keyboard Shortcuts command lists.
      bindFlags = flags: description: key: dsp: {
        _args = [
          key
          dsp
          (flags // { inherit description; })
        ];
      };
      bind = bindFlags { };
      bindRepeat = bindFlags { repeating = true; };
      bindLocked = bindFlags { locked = true; };
      bindLockedRepeat = bindFlags {
        locked = true;
        repeating = true;
      };
      bindMouse = bindFlags { mouse = true; };
      bindUninhibited = bindFlags { dont_inhibit = true; };

      resize =
        x: y: mkLuaInline "hl.dsp.window.resize({ x = ${toString x}, y = ${toString y}, relative = true })";
      toggleScratchpad = mkLuaInline ''hl.dsp.workspace.toggle_special("scratchpad")'';
      toScratchpad = mkLuaInline ''hl.dsp.window.move({ workspace = "special:scratchpad", follow = false })'';
      vicinae = link: execRaw ''vicinae deeplink "vicinae://launch/${link}"'';

      workspaces = lib.range 1 9;

      lidSwitch = osConfig.local.hyprland.lidSwitch or null;
      lidMonitor =
        if lidSwitch != null then
          lib.lists.findFirst (m: m.output == lidSwitch.output) null osConfig.local.hyprland.monitors
        else
          null;
      lidBinds = lib.optionals (lidSwitch != null && lidMonitor != null) [
        (bindLocked "Lock when the lid closes" "switch:on:${lidSwitch.name}" (exec "qs ipc call lock lock"))
      ];

      workspaceRules = [
        {
          class = "^(ardia)$";
          workspace = 2;
        }
        {
          class = "^(t3code|com\\.t3tools\\.T3Code)$";
          workspace = 1;
        }
        {
          class = "^(bulwark)$";
          workspace = 3;
        }
        {
          class = "^(discord)$";
          workspace = 5;
        }
        {
          class = "^(fluffychat)$";
          workspace = 5;
        }
        {
          class = "^(slack)$";
          workspace = 5;
        }
        {
          class = "^(signal)$";
          workspace = 5;
        }
        {
          class = "^(zenity)$";
          workspace = 6;
        }
        # Making things: the Craft apps, Blender, RapidRAW and the slicer.
        {
          class = "^(OrcaSlicer|Blender|rapidraw|ai\\.storyteller\\..+|io\\.tangencylabs\\.solidcraft)$";
          workspace = 6;
        }
        {
          class = "^(feishin)$";
          workspace = 7;
        }
      ];
      floatRules = [
        {
          match.class = "^(folio-chooser|folio-preview)$";
          float = true;
          center = true;
        }
      ];
      simulatorRules = [
        {
          match.class = "^(Emulator|Simulator)$";
          float = true;
          pin = true;
        }
      ];
    in
    {
      home = {
        packages = [ pkgs.wl-clipboard ];

        # The NetBird tray writes its preferences here and shows its welcome
        # window until they say it was finished; the server is set up by the
        # system, so it is marked finished. Having set up autostart once keeps
        # it from adding a second launch beside the service below.
        activation.netbirdUiPreferences = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          file="$HOME/.config/netbird/ui-preferences.json"
          temp_file=$(mktemp)
          { [ -f "$file" ] && cat "$file" || echo '{}'; } | ${lib.getExe pkgs.jq} \
            '.onboardingCompleted = true | .autostartInitialized = true' > "$temp_file"
          if [ ! -f "$file" ] || ! cmp -s "$temp_file" "$file"; then
            $DRY_RUN_CMD install -D -m 0600 "$temp_file" "$file"
          fi
          rm -f "$temp_file"
        '';

        sessionVariables = {
          ELECTRON_OZONE_PLATFORM_HINT = "auto";
          # Send GTK 3/4 file dialogs through the portal's file chooser.
          GTK_USE_PORTAL = "1";
          GDK_DEBUG = "portals";
        };
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [ ".config/netbird" ];
      };

      # Wayscriber's status bar and help screen in the shell's look. Its
      # toolbars and menus have fixed colours. It writes this file when a
      # toolbar is pinned or a preset saved; those changes only last until the
      # daemon restarts, which the ephemeral home already did to them.
      xdg.configFile."wayscriber/config.toml".source =
        let
          rgba =
            hexColor: alpha:
            map (i: lib.fromHexString (builtins.substring i 2 (lib.removePrefix "#" hexColor)) / 255.0) [
              0
              2
              4
            ]
            ++ [ alpha ];
          black = [
            0.0
            0.0
            0.0
            1.0
          ];
        in
        (pkgs.formats.toml { }).generate "wayscriber-config.toml" {
          ui.status_bar_style = {
            bg_color = black;
            text_color = rgba colors.text 1.0;
          };
          ui.help_overlay_style = {
            font_family = "Geist";
            bg_color = black;
            border_color = [
              1.0
              1.0
              1.0
              0.08
            ];
            border_width = 1.0;
            text_color = rgba colors.text 1.0;
          };
        };

      systemd.user.services = {
        # Kept running so the draw-on-screen key shows the overlay at once.
        wayscriber = {
          Unit = {
            Description = "Wayscriber screen annotation";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
            X-Restart-Triggers = [ "${config.xdg.configFile."wayscriber/config.toml".source}" ];
          };
          Service = {
            ExecStart = "${lib.getExe pkgs.wayscriber} --daemon --no-tray";
            Restart = "on-failure";
            RestartSec = 3;
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };

        # Started by the keyboard's udev rule each time it enumerates.
        wooting-60he-v2-gaming = {
          Unit.Description = "Resend gaming mode to the Wooting 60HE v2";
          Service = {
            Type = "oneshot";
            ExecStart = "${wootingGaming} sync";
          };
        };

        netbird-ui = {
          Unit = {
            Description = "NetBird tray UI";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
          };
          Service = {
            ExecStart = "/run/current-system/sw/bin/netbird-ui";
            Restart = "on-failure";
            RestartSec = 3;
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };

        # The tray ships with the tailscale CLI; the module makes this user its
        # operator so the tray can log in and toggle the connection.
        tailscale-systray = {
          Unit = {
            Description = "Tailscale tray UI";
            PartOf = [ "graphical-session.target" ];
            After = [ "graphical-session.target" ];
          };
          Service = {
            ExecStart = "/run/current-system/sw/bin/tailscale systray";
            Restart = "on-failure";
            RestartSec = 3;
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };

      wayland.windowManager.hyprland = {
        enable = true;
        package = null;
        portalPackage = null;
        systemd.variables = [ "--all" ];
        configType = "lua";

        # Kanata's layer follows gaming mode and the focused window. Gaming mode
        # drops the home-row mods, lets the touchpad work while keys are held so
        # holding WASD works in games, and turns on the Wooting's Rappy Snappy.
        # Ghostty gets a layer without the Mac text shortcuts because the shell
        # does its own line editing. Gaming mode starts off with every config
        # load, so the keyboard is told on each of them.
        extraConfig = ''
          local gaming = false
          local kanataLayer

          local function syncWooting()
            hl.exec_cmd("${wootingGaming} " .. (gaming and "on" or "off"))
          end

          local function syncKanata(window)
            local layer = "base"
            if gaming then
              layer = "nomods"
            elseif window and window.class == "com.mitchellh.ghostty" then
              layer = "terminal"
            end
            if layer == kanataLayer then
              return
            end
            kanataLayer = layer
            hl.exec_cmd(string.format(
              [[printf '{"ChangeLayer":{"new":"%s"}}' | ${nc} -N -w1 127.0.0.1 ${kanataPort}]],
              layer
            ))
          end

          hl.on("window.active", syncKanata)
          hl.on("hyprland.start", function()
            syncKanata(hl.get_active_window())
            syncWooting()
          end)
          hl.on("config.reloaded", function()
            syncKanata(hl.get_active_window())
            syncWooting()
          end)
          hl.on("hyprland.shutdown", function() hl.exec_cmd("${wootingGaming} off") end)

          hl.bind("CTRL + SUPER + G", function()
            gaming = not gaming
            hl.config({ input = { touchpad = { disable_while_typing = not gaming } } })
            syncKanata(hl.get_active_window())
            syncWooting()
            hl.exec_cmd("qs ipc call session setGaming " .. tostring(gaming))
          end, { description = "Gaming mode" })
        '';

        settings = {
          monitor = osConfig.local.hyprland.monitors;

          config = {
            ecosystem = {
              no_update_news = true;
              no_donation_nag = true;
            };

            general = {
              border_size = windows.border.width;
              gaps_in = windows.gaps.inner;
              gaps_out = windows.gaps.outer;
              resize_on_border = true;
              no_focus_fallback = true;
              "col.active_border" = hex windows.border.active;
              "col.inactive_border" = hex windows.border.inactive;
            };

            decoration = {
              rounding = 12;
              blur.enabled = false;
              shadow = {
                range = 30;
                render_power = 4;
                offset = "0 5";
                color = "0x00000070";
              };
            };

            animations.enabled = false;

            input = {
              kb_variant = "mac";
              repeat_rate = 65;
              repeat_delay = 150;
              accel_profile = "flat";
              sensitivity = -0.2;
              follow_mouse = 0;

              touchpad = {
                natural_scroll = true;
                scroll_factor = 0.3;
                disable_while_typing = true;
                clickfinger_behavior = true;
                tap_to_click = true;
              };
            };

            group = {
              auto_group = false;
              groupbar = {
                enabled = false;
                render_titles = false;
              };
            };

            misc = {
              disable_hyprland_logo = true;
              disable_splash_rendering = true;
              disable_watchdog_warning = true;
              font_family = "GeistMono Nerd Font";
              mouse_move_enables_dpms = true;
              key_press_enables_dpms = true;
              middle_click_paste = false;
              focus_on_activate = true;
              # Blender runs MCP calls and first renders on its UI thread, so
              # it misses pings for a while without hanging. The setting is
              # global; 20 is the most Hyprland allows.
              anr_missed_pings = 20;
              # The shell takes the lock back if it restarts while locked.
              allow_session_lock_restore = true;
            };

            cursor.no_warps = true;
            binds.workspace_back_and_forth = true;
          };

          bind = [
            (bind "Focus the window on the left" "ALT + H" (movefocus "left"))
            (bind "Focus the window below" "ALT + J" (movefocus "down"))
            (bind "Focus the window above" "ALT + K" (movefocus "up"))
            (bind "Focus the window on the right" "ALT + L" (movefocus "right"))

            (bind "Move the window left" "ALT + SHIFT + H" (movewindow "left"))
            (bind "Move the window down" "ALT + SHIFT + J" (movewindow "down"))
            (bind "Move the window up" "ALT + SHIFT + K" (movewindow "up"))
            (bind "Move the window right" "ALT + SHIFT + L" (movewindow "right"))

            (bindRepeat "Narrow the window" "ALT + minus" (resize (-40) 0))
            (bindRepeat "Widen the window" "ALT + equal" (resize 40 0))
            (bindRepeat "Shorten the window" "ALT + SHIFT + minus" (resize 0 (-40)))
            (bindRepeat "Heighten the window" "ALT + SHIFT + equal" (resize 0 40))
          ]
          ++ map (n: bind "Go to workspace ${toString n}" "ALT + ${toString n}" (focusWorkspace n)) workspaces
          ++ map (
            n:
            bind "Move the window to workspace ${toString n}" "ALT + SHIFT + ${toString n}" (moveToWorkspace n)
          ) workspaces
          ++ [
            (bind "Float or tile the window" "ALT + 0" togglefloating)
            (bind "Fullscreen" "CTRL + SUPER + F" fullscreenToggle)
            (bind "Show or hide the scratchpad" "ALT + grave" toggleScratchpad)
            (bind "Send the window to the scratchpad" "ALT + SHIFT + grave" toScratchpad)
            (bind "Close the window" "CTRL + Q" closewindow)
            (bind "Force quit the window" "CTRL + SHIFT + Q" killwindow)
            (bindUninhibited "Let the window take the desktop shortcuts" "ALT + ESCAPE" toggleShortcutsInhibit)

            (bind "New terminal window" "ALT + RETURN" (exec newTerminal))
            (bind "Browser" "ALT + B" (exec "ardia"))
            (bind "Files" "ALT + F" (exec "folio"))
            (bind "Launcher" "CTRL + SPACE" (exec "vicinae toggle"))
            (bind "Switch windows" "CTRL + Tab" (vicinae "wm/switch-windows"))
            (bind "Clipboard history" "CTRL + SUPER + V" (vicinae "clipboard/history"))
            (bind "Emoji and symbols" "CTRL + SUPER + SPACE" (vicinae "core/search-emojis"))
            (bind "Search keyboard shortcuts" "CTRL + SHIFT + slash" (exec "keyboard-shortcuts"))
            (bind "Calendar" "CTRL + SUPER + C" (exec "qs ipc call bar toggle clock"))
            (bind "Notifications" "CTRL + SUPER + N" (exec "qs ipc call bar toggle notifications"))
            (bind "Start or stop dictating" "CTRL + SHIFT + SPACE" (exec "vicinae dictation toggle"))

            (bind "Lock the screen" "CTRL + SUPER + Q" (exec "qs ipc call lock lock"))
            (bind "Sleep" "CTRL + SUPER + S" (exec "${systemctl} suspend"))

            (bind "Screenshot of the screen" "CTRL + SHIFT + 3" (exec "screen-capture screen"))
            (bind "Screenshot of an area" "CTRL + SHIFT + 4" (exec "screen-capture area"))
            (bind "Start or stop a screen recording" "CTRL + SHIFT + 5" (exec "qs ipc call recorder toggle"))
            (bind "Copy text or a QR code from the screen" "CTRL + SHIFT + 2" (exec "screen-capture text"))
            (bind "Pick a colour" "XF86Launch1" (exec "${lib.getExe pkgs.hyprpicker} -a"))
            (bind "Draw on screen" "SUPER + ALT + D" (exec "${lib.getExe pkgs.wayscriber} --daemon-toggle"))
            # T3 Code snapshot on both Shift keys. A key is not yet a modifier
            # when its own press is matched, so these fire only when the other
            # Shift is already held.
            (bind "T3 Code snapshot" "SHIFT + Shift_L" (global "com.t3tools.T3Code:capture-window"))
            (bind "T3 Code snapshot" "SHIFT + Shift_R" (global "com.t3tools.T3Code:capture-window"))

            (bindLockedRepeat "Volume up" "XF86AudioRaiseVolume" (exec "qs ipc call audio up"))
            (bindLockedRepeat "Volume down" "XF86AudioLowerVolume" (exec "qs ipc call audio down"))
            (bindLockedRepeat "Brighter" "XF86MonBrightnessUp" (exec "qs ipc call brightness up"))
            (bindLockedRepeat "Dimmer" "XF86MonBrightnessDown" (exec "qs ipc call brightness down"))
            (bindLocked "Keyboard backlight" "XF86KbdLightOnOff" (exec "qs ipc call brightness keyboard"))
            (bindLocked "Mute" "XF86AudioMute" (exec "qs ipc call audio mute"))
            (bindLocked "Mute the microphone" "XF86AudioMicMute" (exec "qs ipc call audio micmute"))
            (bindLocked "Play or pause" "XF86AudioPlay" (exec "qs ipc call media playPause"))
            (bindLocked "Play or pause" "XF86AudioPause" (exec "qs ipc call media playPause"))
            (bindLocked "Next track" "XF86AudioNext" (exec "qs ipc call media next"))
            (bindLocked "Previous track" "XF86AudioPrev" (exec "qs ipc call media previous"))

            (bindMouse "Move the window" "ALT + mouse:272" drag)
            (bindMouse "Resize the window" "ALT + mouse:273" resizeMouse)
          ]
          ++ lidBinds;

          window_rule =
            (map (r: {
              match = removeAttrs r [ "workspace" ];
              inherit (r) workspace;
            }) workspaceRules)
            ++ floatRules
            ++ simulatorRules;
        };
      };
    };
}
