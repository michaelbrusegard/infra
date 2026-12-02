let
  palette = import ../theme/_palette.nix;
  port = 3773;
  policyDirectory = "/Library/Application Support/T3Code";

  # T3 reads a machine-wide managed policy at startup and refuses to start on
  # one it cannot use, so it comes from the users who run T3 here.
  policy =
    class:
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      homes = lib.filter (home: home.programs.t3code.enable) (lib.attrValues config.home-manager.users);
      policies = map (home: home.local.t3code.policy) homes;
      json = (pkgs.formats.json { }).generate "t3code-policy.json" (
        lib.foldl' lib.recursiveUpdate { } policies
      );
      # The same check T3 runs at startup, with the T3 this machine runs.
      file =
        pkgs.runCommand "t3code-policy.json"
          { nativeBuildInputs = [ (lib.head homes).programs.t3code.package ]; }
          ''
            HOME=$TMPDIR t3 policy check ${json}
            cp ${json} $out
          '';
    in
    lib.mkIf (homes != [ ]) (
      if class == "nixos" then
        {
          # A copy rather than a link into the store, owned by root.
          environment.etc."t3code/policy.json" = {
            source = file;
            mode = "0444";
          };
        }
      else
        {
          system.activationScripts.postActivation.text = ''
            install -d -m 0755 "${policyDirectory}"
            install -m 0644 -o root -g wheel ${file} "${policyDirectory}/policy.json"
          '';
        }
    );
in
{
  flake.modules.nixos.t3code = policy "nixos";
  flake.modules.darwin.t3code = policy "darwin";

  flake.modules.homeManager.ai =
    {
      config,
      lib,
      pkgs,
      isWsl,
      homePersistenceRoot ? null,
      ...
    }:
    let
      jsonFormat = pkgs.formats.json { };
      locked = value: {
        inherit value;
        locked = true;
      };

      # T3 only lists custom Claude models that declare capabilities, and passes
      # effort through only when the model offers it.
      claudeCustomModels = map (entry: {
        slug = entry.model;
        name = entry.label;
        capabilities.optionDescriptors = [
          {
            id = "effort";
            label = "Reasoning";
            type = "select";
            options = [
              {
                id = "low";
                label = "Low";
              }
              {
                id = "medium";
                label = "Medium";
              }
              {
                id = "high";
                label = "High";
                isDefault = true;
              }
              {
                id = "xhigh";
                label = "Extra High";
              }
              {
                id = "max";
                label = "Max";
              }
            ];
          }
        ];
      }) config.programs.claude-code.settings.modelPicker.options;

      # T3 has no Catppuccin theme of its own. It derives the rest of the
      # palette from canvas and accent.
      theme = {
        id = "catppuccin-${palette.flavor}";
        file = pkgs.writeText "t3-theme.json" (
          builtins.toJSON (
            with palette.colors;
            {
              version = 1;
              name = "Catppuccin ${lib.toSentenceCase palette.flavor}";
              appearance = "dark";
              canvas = base;
              accent = palette.colors.${palette.accent};
              colors = {
                chrome = mantle;
                sidebar = mantle;
                surfaceRaised = surface0;
                inherit text;
                textMuted = subtext0;
                border = surface0;
                accentForeground = base;
                error = red;
                warning = yellow;
                codeBackground = mantle;
                terminalBackground = base;
                terminalForeground = text;
                terminalCursor = rosewater;
                terminalSelection = surface2;
              };
            }
          )
        );
      };

      netbirdCli =
        if pkgs.stdenv.hostPlatform.isDarwin then
          "/opt/homebrew/bin/netbird"
        else
          "/run/current-system/sw/bin/netbird";

      # The desktop app's server listens on loopback only. Expose its port on
      # the NetBird address without a second server or the LAN interfaces.
      forwarder = pkgs.writeShellApplication {
        name = "t3code-netbird-forward";
        runtimeInputs = [
          pkgs.jq
          pkgs.nmap
        ];
        text = ''
          # Give the background listener its own process group so its connection
          # workers cannot retain the listening socket after a restart.
          set -m

          # Tailscale also hands out 100.64.0.0/10 addresses, so ask the daemon
          # rather than guessing from interface addresses. Use the system CLI:
          # NixOS's wrapper knows the client's socket path.
          get_netbird_ip() {
            ${netbirdCli} status --json 2>/dev/null \
              | jq -r '.netbirdIp // empty | split("/")[0] // empty' || true
          }

          forward_pid=""

          stop_forwarder() {
            if [ -n "$forward_pid" ]; then
              kill -- "-$forward_pid" 2>/dev/null || true
              wait "$forward_pid" 2>/dev/null || true
            fi
            forward_pid=""
          }

          trap stop_forwarder EXIT
          trap 'exit 0' INT TERM

          while true; do
            netbird_ip=$(get_netbird_ip)

            if [ -z "$netbird_ip" ]; then
              sleep 5
              continue
            fi

            echo "Forwarding $netbird_ip:${toString port} to 127.0.0.1:${toString port}"
            ncat -4 --listen --keep-open "$netbird_ip" ${toString port} \
              --sh-exec "ncat -4 127.0.0.1 ${toString port}" &
            forward_pid=$!

            while kill -0 "$forward_pid" 2>/dev/null; do
              sleep 5
              current_ip=$(get_netbird_ip)
              if [ "$current_ip" != "$netbird_ip" ]; then
                echo "NetBird address changed from $netbird_ip to ''${current_ip:-unavailable}"
                break
              fi
            done

            stop_forwarder
            sleep 5
          done
        '';
      };

    in
    {
      options.local.t3code.policy = lib.mkOption {
        inherit (jsonFormat) type;
        default = { };
        description = "T3 Code's managed policy, written for the whole machine by the system half of this feature.";
      };

      config = lib.mkIf (!isWsl) (
        lib.mkMerge [
          {
            programs.t3code = {
              enable = true;
              # Only what differs from T3's defaults. The fonts are the desktop's.
              clientSettings = {
                appearanceContrast = 150;
                followUpBehavior = "queue";
                notificationMode = "notifications";
                fontFamilySans = "Geist";
                fontFamilyComposer = "Geist";
                fontFamilyCode = "GeistMono Nerd Font";
                fontFamilyTerminal = "GeistMono Nerd Font";
              };
            };

            # Locked settings override settings.json and show as managed in the
            # app; the rest are defaults a machine keeps its own value for.
            local.t3code.policy = {
              schemaVersion = 1;
              organization = "infra";
              limits.telemetry = false;
              settings =
                lib.mapAttrs (_: locked) {
                  addProjectBaseDirectory = "~/Projects";
                  autoResumeLimitedThreads = true;
                  branchNamePrefix = "";
                  defaultAutoPull = true;
                  defaultModelSelection = {
                    instanceId = "claudeAgent";
                    model = config.programs.claude-code.settings.model;
                    options = [
                      {
                        id = "effort";
                        value = config.programs.claude-code.settings.effortLevel;
                      }
                    ];
                  };
                  defaultThreadEnvMode = "worktree";
                  deviceOnboardingCompleted = true;
                  enableAgentDeviceAccess = true;
                  enableDeviceSupport = true;
                  # Nix updates the providers.
                  enableProviderUpdateChecks = false;
                  guestSharingEnabled = true;
                  idleCompaction = "onReturn";
                  linkedEnvironmentsEnabled = true;
                  promptSuggestionsEnabled = true;
                  removeAgentCreditsOnMerge = true;
                  reviewGuidesEnabled = true;
                  sidebarAutoSettleAfterDays = null;
                  sidebarAutoSettleKeepPullRequests = true;
                  simlockDeviceHostsEnabled = true;
                  snoozeLimitedThreads = true;
                  snoozePresets = [
                    {
                      kind = "after";
                      minutes = 60;
                    }
                    {
                      kind = "after";
                      minutes = 180;
                    }
                    {
                      kind = "at";
                      day = "tomorrow";
                      time = "09:00";
                    }
                    {
                      kind = "at";
                      day = "monday";
                      time = "09:00";
                    }
                    {
                      kind = "after";
                      minutes = 4320;
                    }
                    {
                      kind = "at";
                      day = "friday";
                      time = "18:00";
                    }
                  ];
                  "storageCleanup.browserArtifactsAfterDays" = 8;
                  "storageCleanup.logsAfterDays" = 8;
                  "storageCleanup.worktreeOnDelete" = true;
                  "storageCleanup.worktreeOnMerge" = true;
                  "storageCleanup.worktreeSettledAfterDays" = 0;
                  "storageCleanup.worktreeUnchanged" = true;
                  # The legacy setting would override the rules above.
                  worktreeCleanup = null;
                  "providerInstances.claudeAgent" = {
                    driver = "claudeAgent";
                    config.customModels = claudeCustomModels;
                  };
                }
                //
                  lib.mapAttrs'
                    (
                      driver: displayName:
                      lib.nameValuePair "providerInstances.${driver}" (locked {
                        inherit driver displayName;
                        enabled = true;
                      })
                    )
                    {
                      antigravity = "Antigravity";
                      opencode = "OpenCode";
                      pi = "Pi";
                    }
                // {
                  favorites = {
                    locked = false;
                    value = [
                      {
                        provider = "claudeAgent";
                        model = "claude-opus-5-5";
                      }
                      {
                        provider = "opencode";
                        model = "moonshotai/kimi-k3.1-pro";
                      }
                      {
                        provider = "claudeAgent";
                        model = "claude-fable-5-2";
                      }
                      {
                        provider = "codex";
                        model = "gpt-6.2-sol";
                      }
                      {
                        provider = "codex";
                        model = "gpt-6.2-astra";
                      }
                    ];
                  };
                };
            };

            # T3 creates fresh worktrees for threads; trust their project
            # environments so the direnv-wrapped agents can start inside them.
            programs.direnv.config.whitelist.prefix = [ "${config.home.homeDirectory}/.t3/worktrees" ];

            # T3 skips symlinked theme files, so this is a copy. It applies a
            # default theme once each time it is set, so one picked in the app
            # stays until it changes here.
            home.activation.t3codeTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              userdata="$HOME/.t3/userdata"
              theme_file="$userdata/themes/${theme.id}.json"
              if ! cmp -s ${theme.file} "$theme_file"; then
                $DRY_RUN_CMD install -D -m 0644 ${theme.file} "$theme_file"
              fi

              settings_file="$userdata/settings.json"
              if ! { [ -f "$settings_file" ] && ${lib.getExe pkgs.jq} -e --arg theme ${theme.id} '.defaultTheme == $theme' "$settings_file" >/dev/null; }; then
                temp_file=$(mktemp)
                { [ -f "$settings_file" ] && cat "$settings_file" || echo '{}'; } | ${lib.getExe pkgs.jq} \
                  --arg theme ${theme.id} --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
                  '.defaultTheme = $theme | .defaultThemeSetAt = $now' > "$temp_file"
                $DRY_RUN_CMD install -D -m 0600 "$temp_file" "$settings_file"
                rm -f "$temp_file"
              fi
            '';

            launchd.agents.t3code-netbird-forward = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
              enable = true;
              config = {
                ProgramArguments = [ (lib.getExe forwarder) ];
                RunAtLoad = true;
                KeepAlive = true;
                StandardOutPath = "/tmp/t3code-netbird-forward.log";
                StandardErrorPath = "/tmp/t3code-netbird-forward.log";
              };
            };

            systemd.user.services.t3code-netbird-forward = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
              Unit = {
                Description = "Expose T3 Code's localhost server on NetBird";
                After = [ "network-online.target" ];
              };
              Service = {
                ExecStart = lib.getExe forwarder;
                Restart = "always";
                RestartSec = 5;
              };
              Install.WantedBy = [ "default.target" ];
            };
          }
          (lib.optionalAttrs (homePersistenceRoot != null) {
            home.persistence.${homePersistenceRoot}.directories = [
              ".config/t3code-v2"
              ".t3"
            ];
          })
        ]
      );
    };
}
