{ config, ... }:
let
  inherit (config) hosts;
  palette = import ../theme/_palette.nix;
  port = 3773;
  policyDirectory = "/Library/Application Support/T3Code";
  # NetBird's own DNS domain for a self-hosted network.
  netbirdDomain = "netbird.selfhosted";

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
      osConfig,
      lib,
      pkgs,
      isWsl,
      homePersistenceRoot ? null,
      ...
    }:
    let
      jsonFormat = pkgs.formats.json { };
      t3 = lib.getExe' config.programs.t3code.package "t3";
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

      serveAtBoot = pkgs.writeShellApplication {
        name = "t3code-serve";
        text = ''
          launch=$HOME/.t3/ssh-launch/boot
          mkdir -p "$launch"
          echo managed >"$launch/managed"
          echo $$ >"$launch/pid"
          exec ${t3} serve --host 127.0.0.1 --port ${toString port} "$HOME"
        '';
      };

      # T3 links to another machine only over https, loopback or Tailscale, not
      # plain http on a NetBird address (pingdotgg/t3code#26840). So each peer
      # gets an ssh forward over NetBird to its loopback port, and the link
      # goes to this machine's end of it. Every machine where this user runs
      # T3 has the same local port for a given peer.
      t3Hosts = lib.attrNames (
        lib.filterAttrs (_: host: host.platform != "wsl" && lib.elem config.home.username host.users) hosts
      );
      peers = removeAttrs (lib.listToAttrs (
        lib.imap0 (index: name: lib.nameValuePair name (3780 + index)) t3Hosts
      )) [ osConfig.networking.hostName ];
      # Straight to the NetBird name: an alias that wakes its machine would
      # wake it on every retry. NetBird already vouches for the peer behind
      # the name, so its host key is trusted the first time.
      ssh =
        peer: options:
        [
          "${pkgs.openssh}/bin/ssh"
          "-o"
          "BatchMode=yes"
          "-o"
          "ProxyCommand=none"
          "-o"
          "HostName=${peer}.${netbirdDomain}"
          "-o"
          "StrictHostKeyChecking=accept-new"
          "-o"
          "ServerAliveInterval=15"
          "-o"
          "ServerAliveCountMax=3"
        ]
        ++ options
        ++ [ peer ];
      tunnel =
        peer: localPort:
        ssh peer [
          "-N"
          "-o"
          "ExitOnForwardFailure=yes"
          "-L"
          "127.0.0.1:${toString localPort}:127.0.0.1:${toString port}"
        ];

      # A link needs a pairing code that the other machine's running server
      # mints, so it is made here rather than declared: over each tunnel, with
      # a code fetched over ssh. One already there is renewed a week before it
      # expires, and one at another address is moved, which T3 only allows by
      # forgetting it first.
      links = pkgs.writeShellApplication {
        name = "t3code-links";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          if ! current=$(${t3} environment list --json 2>/dev/null); then
            echo "T3 Code is not running here"
            exit 0
          fi
          renew_before=$(( $(date +%s) + 7 * 24 * 3600 ))

          # link_peer <peer> <url> <ssh command...>
          link_peer() {
            local peer=$1 url=$2
            shift 2

            local environment_id
            if ! environment_id=$(curl -fs -m 5 "$url/.well-known/t3/environment" | jq -er .environmentId); then
              echo "$peer: nothing answers at $url"
              return
            fi

            local link
            link=$(jq -c --arg id "$environment_id" 'first(.[] | select(.environmentId == $id)) // empty' <<<"$current")
            if [ -n "$link" ] && jq -e --arg url "$url" --argjson before "$renew_before" '
              (.urls | index($url)) != null
              and (.expiresAt | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) > $before
            ' <<<"$link" >/dev/null; then
              return
            fi

            local code
            code=$("$@" t3 auth pairing create --ttl 5m --label "link-from-${osConfig.networking.hostName}" --json 2>/dev/null \
              | jq -r '.credential // empty' || true)
            if [ -z "$code" ]; then
              echo "$peer: no pairing code over ssh"
              return
            fi

            if [ -n "$link" ] && ! jq -e --arg url "$url" '.urls | index($url) != null' <<<"$link" >/dev/null; then
              ${t3} environment unlink "$environment_id"
            fi
            ${t3} environment link "$url" --pairing-code "$code" --access full-access || true
          }

          ${lib.concatStrings (
            lib.mapAttrsToList (peer: localPort: ''
              link_peer ${peer} http://127.0.0.1:${toString localPort} ${lib.escapeShellArgs (ssh peer [ ])}
            '') peers
          )}
        '';
      };

    in
    {
      options.local.t3code.serveAtBoot = lib.mkEnableOption "T3 Code's server from boot, for a machine used from the others";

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
                snapShotEnabled = true;
                # Next to the screenshot shortcuts: Command on the Mac, Control
                # elsewhere. Hyprland holds this bind on Linux
                # (modules/features/hyprland.nix).
                snapShotShortcut = {
                  key = "6";
                  modKey = true;
                  shiftKey = true;
                  metaKey = false;
                  ctrlKey = false;
                  altKey = false;
                };
              };
            };

            # Locked settings override settings.json and show as managed in the
            # app.
            local.t3code.policy = {
              schemaVersion = 1;
              organization = "infra";
              limits = {
                telemetry = false;
                # The machines reach each other over NetBird, not T3's relay.
                connect = false;
                # Nix updates T3.
                updates.mode = "off";
              };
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
                  # Every other machine's simulators and emulators, over ssh. A
                  # machine whose alias wakes it is reached through its check
                  # alias, so listing devices does not wake it.
                  deviceHosts = map (
                    peer:
                    let
                      inherit (hosts.${peer}) update;
                    in
                    {
                      kind = "ssh";
                      id = peer;
                      label = peer;
                      target = if update != null && update.check != null then update.check else peer;
                    }
                  ) (lib.attrNames peers);
                  deviceOnboardingCompleted = true;
                  enableAgentDeviceAccess = true;
                  enableDeviceSupport = true;
                  # Nix updates the providers.
                  enableProviderUpdateChecks = false;
                  # Locked like the rest, or the app's own list would win.
                  favorites = [
                    {
                      provider = "claudeAgent";
                      model = "claude-opus-5-6";
                    }
                    {
                      provider = "claudeAgent";
                      model = "claude-fable-5-2";
                    }
                    {
                      provider = "opencode";
                      model = "moonshotai/kimi-k3.1-pro";
                    }
                    {
                      provider = "opencode";
                      model = "asgard-openrouter/deepseek-v4-1-flash";
                    }
                    {
                      provider = "opencode";
                      model = "asgard-openrouter/qwen4-max";
                    }
                    {
                      provider = "codex";
                      model = "gpt-6.3-astra";
                    }
                  ];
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
                  workflowsEnabled = true;
                  # A locked provider instance also locks its usage consent,
                  # so the app's Allow cannot grant it.
                  "providerInstances.claudeAgent" = {
                    driver = "claudeAgent";
                    usageAccess = "allowed";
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
                        usageAccess = "allowed";
                      })
                    )
                    {
                      antigravity = "Antigravity";
                      codex = "Codex";
                      opencode = "OpenCode";
                      pi = "Pi";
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

            # T3 Code caps its agents at nearly all the RAM and not their swap,
            # which zram keeps in RAM too, so an agent that outgrows it leaves
            # the kernel no pages for the network. The cap is on app.slice, not
            # T3 Code's own slice, because agents start long builds with
            # `systemd-run --user`, which puts them in app.slice beside it. A
            # drop-in, not a unit file: Home Manager restarts a slice it gains
            # or loses a unit file for, killing everything in it, and a
            # daemon-reload already applies this.
            xdg.configFile."systemd/user/app.slice.d/memory.conf" = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
              text = ''
                [Slice]
                MemoryMax=75%
                MemorySwapMax=1G
              '';
            };

            launchd.agents = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
              {
                t3code-netbird-forward = {
                  enable = true;
                  config = {
                    ProgramArguments = [ (lib.getExe forwarder) ];
                    RunAtLoad = true;
                    KeepAlive = true;
                    StandardOutPath = "/tmp/t3code-netbird-forward.log";
                    StandardErrorPath = "/tmp/t3code-netbird-forward.log";
                  };
                };
                t3code-links = {
                  enable = true;
                  config = {
                    ProgramArguments = [ (lib.getExe links) ];
                    RunAtLoad = true;
                    StartInterval = 900;
                    StandardOutPath = "/tmp/t3code-links.log";
                    StandardErrorPath = "/tmp/t3code-links.log";
                  };
                };
              }
              // lib.mapAttrs' (
                peer: localPort:
                lib.nameValuePair "t3code-tunnel-${peer}" {
                  enable = true;
                  config = {
                    ProgramArguments = tunnel peer localPort;
                    RunAtLoad = true;
                    KeepAlive = true;
                    ThrottleInterval = 30;
                    StandardErrorPath = "/tmp/t3code-tunnel-${peer}.log";
                  };
                }
              ) peers
            );

            systemd.user = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
              services = {
                t3code-netbird-forward = {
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
                t3code-links = {
                  Unit.Description = "Link T3 Code to its other machines";
                  Service = {
                    Type = "oneshot";
                    ExecStart = lib.getExe links;
                  };
                };
              }
              // lib.optionalAttrs config.local.t3code.serveAtBoot {
                # Started as another machine's app starts it over SSH, marked
                # managed, so the desktop app here stops it and takes over the
                # T3 home when opened. Once the app quits it serves again.
                t3code-serve = {
                  Unit.Description = "Serve T3 Code until the desktop app takes over";
                  Service = {
                    ExecStart = lib.getExe serveAtBoot;
                    # It prints a pairing code, which must not reach the journal.
                    StandardOutput = "null";
                    Restart = "always";
                    RestartSec = 30;
                  };
                  Install.WantedBy = [ "default.target" ];
                };
              }
              // lib.mapAttrs' (
                peer: localPort:
                lib.nameValuePair "t3code-tunnel-${peer}" {
                  Unit = {
                    Description = "Forward T3 Code on ${peer} to port ${toString localPort} over NetBird";
                    After = [ "network-online.target" ];
                  };
                  Service = {
                    ExecStart = lib.escapeShellArgs (tunnel peer localPort);
                    Restart = "always";
                    RestartSec = 30;
                  };
                  Install.WantedBy = [ "default.target" ];
                }
              ) peers;
              timers.t3code-links = {
                Unit.Description = "Link T3 Code to its other machines";
                Timer = {
                  OnStartupSec = "2min";
                  OnUnitActiveSec = "15min";
                };
                Install.WantedBy = [ "timers.target" ];
              };
            };
          }
          (lib.optionalAttrs (homePersistenceRoot != null) {
            # .local/share/t3code holds the Hyprland capture helper that
            # Settings → SnapShots installs; without it every snapshot fails.
            home.persistence.${homePersistenceRoot}.directories = [
              ".config/t3code-v2"
              ".local/share/t3code"
              ".t3"
            ];
          })
        ]
      );
    };
}
