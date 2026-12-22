{ inputs, ... }:
{
  flake.modules.homeManager.ai =
    {
      pkgs,
      config,
      osConfig,
      lib,
      isWsl,
      homePersistenceRoot ? null,
      ...
    }:
    let
      slackCli = pkgs.slack-cli.override { tokenFile = config.secrets.keys.slackTokenFile; };
      # Skill scripts such as babysit-pr's pr-wait use `#!/usr/bin/env python3`,
      # which NixOS cannot resolve outside a dev shell.
      skillsDir = pkgs.runCommand "agent-skills" { buildInputs = [ pkgs.python3 ]; } ''
        cp -r ${pkgs.tstack-skills} "$out"
        chmod -R u+w "$out"
        cp -r ${./skills}/. "$out"
        cp -r ${slackCli}/share/slack-cli/skills/slack "$out/slack"
        chmod -R u+w "$out"
        patchShebangs "$out"
      '';
      # Codex, Pi, OpenCode, and Antigravity read ~/.agents/skills; Claude Code
      # reads only its own directory. Link skills one by one to leave room for
      # unmanaged ones, and avoid the modules' skills options, which read the
      # store at eval time.
      skillsIn =
        dir: lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir dir));
      skillNames = skillsIn "${inputs.tstack}/skills" ++ skillsIn ./skills ++ [ "slack" ];
      skillFilesIn =
        directory: recursive:
        lib.listToAttrs (
          map (
            name:
            lib.nameValuePair "${directory}/${name}" {
              source = "${skillsDir}/${name}";
              inherit recursive;
            }
          ) skillNames
        );
      # Not AGENTS.md: agents would also load that as rules for editing this folder.
      agentInstructions = ./instructions.md;
      cliproxy = {
        baseUrl = "https://ai.asgard.michaelbrusegard.com";
        # A non-secret placeholder: NetBird authenticates the device and injects
        # the upstream credential. GUI apps must not depend on shell exports.
        apiKey = "netbird";
      };
      # Pi 1.5.2's catalog predates GPT-6.2. These mirror its built-in OpenAI
      # GPT-6.1 Sol entry with OpenAI's published prices; drop them once Pi
      # ships the models itself.
      piOpenAIGpt =
        {
          id,
          name,
          cost,
        }:
        {
          inherit id name cost;
          reasoning = true;
          input = [
            "text"
            "image"
          ];
          contextWindow = 272000;
          maxTokens = 128000;
          thinkingLevelMap = {
            off = null;
            minimal = null;
            low = "low";
            medium = "medium";
            high = "high";
            xhigh = "xhigh";
            max = "max";
          };
          compat = {
            supportsStrictMode = true;
            supportsOpenAIGrammarTools = true;
            supportsAdditionalTools = true;
            supportsToolSearch = true;
            supportsMidConvoSystemMessages = true;
            supportsExplicitPromptCacheMode = true;
            supportsMidConvoEffort = true;
          };
        };
      # Route Pi's built-in providers through the gateway, keeping their catalogs.
      piModels.providers =
        lib.recursiveUpdate
          (lib.mapAttrs
            (_: baseUrl: {
              inherit baseUrl;
              inherit (cliproxy) apiKey;
            })
            {
              anthropic = cliproxy.baseUrl;
              openai = "${cliproxy.baseUrl}/v1";
              moonshotai = "${cliproxy.baseUrl}/v1";
            }
          )
          {
            openai.models = [
              (piOpenAIGpt {
                id = "gpt-6.2-sol";
                name = "GPT-6.2 Sol";
                cost = {
                  input = 2;
                  output = 10;
                  cacheRead = 0.1;
                  cacheWrite = 2.5;
                  tiers = [
                    {
                      inputTokensAbove = 272000;
                      input = 4;
                      output = 15;
                      cacheRead = 0.2;
                      cacheWrite = 5;
                    }
                  ];
                };
              })
              (piOpenAIGpt {
                id = "gpt-6.3-astra";
                name = "GPT-6.3 Astra";
                cost = {
                  input = 8;
                  output = 40;
                  cacheRead = 0.4;
                  cacheWrite = 10;
                  tiers = [
                    {
                      inputTokensAbove = 272000;
                      input = 16;
                      output = 60;
                      cacheRead = 0.8;
                      cacheWrite = 20;
                    }
                  ];
                };
              })
              (piOpenAIGpt {
                id = "gpt-6.2-astra";
                name = "GPT-6.2 Astra";
                cost = {
                  input = 8;
                  output = 40;
                  cacheRead = 0.4;
                  cacheWrite = 10;
                  tiers = [
                    {
                      inputTokensAbove = 272000;
                      input = 16;
                      output = 60;
                      cacheRead = 0.8;
                      cacheWrite = 20;
                    }
                  ];
                };
              })
            ];
          };
      # The gateway translates Anthropic Messages for its other models, but
      # Claude Code's discovery keeps only IDs containing "claude".
      claudeGatewayModels = [
        {
          model = "gpt-6.2-sol";
          label = "GPT-6.2 Sol";
        }
        {
          model = "gpt-6.1-terra";
          label = "GPT-6.1 Terra";
        }
        {
          model = "gpt-6-luna";
          label = "GPT-6 Luna";
        }
        {
          model = "gpt-6.3-astra";
          label = "GPT-6.3 Astra";
        }
        {
          model = "gpt-6.2-astra";
          label = "GPT-6.2 Astra";
        }
        {
          model = "kimi-k3.1-pro";
          label = "Kimi K3.1 Pro";
        }
      ];
      # In the environment as well as settings.json, so Claude Code reaches the
      # gateway when a caller skips the settings: Vicinae runs it with
      # `--setting-sources ""`.
      claudeEnv = {
        ANTHROPIC_BASE_URL = cliproxy.baseUrl;
        ANTHROPIC_AUTH_TOKEN = cliproxy.apiKey;
        CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY = "1";
        # Claude Code otherwise drops effort for model IDs it doesn't know.
        CLAUDE_CODE_ALWAYS_ENABLE_EFFORT = "1";
        # Send Anthropic no metrics, error reports, surveys, or /feedback
        # transcripts, which are kept for up to 5 years. Nix handles updates.
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
      };
      # OpenCode would also load ~/.claude/CLAUDE.md and ~/.claude/skills,
      # which repeat the AGENTS.md and ~/.agents/skills it already reads.
      opencodeWithoutClaude = pkgs.symlinkJoin {
        inherit (pkgs.opencode) name version meta;
        paths = [ pkgs.opencode ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/${pkgs.opencode.meta.mainProgram} \
            --set OPENCODE_DISABLE_CLAUDE_CODE_PROMPT 1 \
            --set OPENCODE_DISABLE_CLAUDE_CODE_SKILLS 1
        '';
      };
      claudeWithGateway = pkgs.symlinkJoin {
        inherit (pkgs.claude-code) name version meta;
        paths = [ pkgs.claude-code ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/claude ${
            lib.concatStringsSep " " (
              lib.mapAttrsToList (name: value: "--set ${name} ${lib.escapeShellArg value}") claudeEnv
            )
          }
        '';
      };
      # Antigravity's Gemini API mode, which offers only Gemini models.
      antigravityWithGateway = pkgs.symlinkJoin {
        inherit (pkgs.antigravity-cli) name version meta;
        paths = [ pkgs.antigravity-cli ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/agy \
            --set GOOGLE_GEMINI_BASE_URL ${cliproxy.baseUrl} \
            --set GEMINI_API_KEY ${cliproxy.apiKey}
        '';
      };
      direnvWrapped =
        package: executable:
        (pkgs.writeShellApplication {
          name = executable;
          # T3 Code starts agents with only PATH from the login shell and a
          # socket on stdin. Nix's bash takes the socket for an ssh session and
          # reads /etc/bashrc, so the bash direnv runs for .envrc would load
          # the system environment over the session's: no ~/.local/bin or the
          # rest of home.sessionPath, and nano for EDITOR. Load both here in
          # login-shell order, so their guards skip them from then on. The
          # system one resets PATH, so direnv is called by its full path.
          text = ''
            if [ -z "''${__NIX_DARWIN_SET_ENVIRONMENT_DONE-}''${__NIXOS_SET_ENVIRONMENT_DONE-}" ]; then
              set +o nounset
              # shellcheck source=/dev/null
              . ${osConfig.system.build.setEnvironment}
              # shellcheck source=/dev/null
              . ${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh
              set -o nounset
            fi
            exec ${lib.getExe pkgs.direnv} exec "$PWD" ${lib.getExe package} "$@"
          '';
        }).overrideAttrs
          (_: {
            inherit (package) version;
          });
    in
    {
      imports = [
        {
          options.local.pi.providers = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
            description = "More providers for Pi's models.json, by ID, such as local models.";
          };
        }
      ];

      programs = {
        # Loc creates fresh worktrees for threads; trust their project
        # environments so the direnv-wrapped agents can start inside them.
        direnv.config.whitelist.prefix = lib.optionals (!isWsl) (
          [
            "${config.home.homeDirectory}/.local/share/loc"
          ]
          # Loc keeps its thread worktrees in Application Support on macOS.
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            "${config.home.homeDirectory}/Library/Application Support/loc/workspaces"
          ]
        );

        # Defaults live in /etc/codex/config.toml (modules/features/codex.nix), so
        # Codex keeps ~/.codex/config.toml for project trust and TUI state.
        codex = {
          enable = true;
          package = direnvWrapped pkgs.codex "codex";
          context = agentInstructions;
        };

        opencode = {
          enable = true;
          package = direnvWrapped opencodeWithoutClaude "opencode";
          # The module writes this straight to the config dir as AGENTS.md.
          context = agentInstructions;
          settings = {
            permission = "allow";
            # Native providers inherit new models and capabilities from models.dev.
            # Disable the OAuth plugins that can replace the configured gateway.
            plugins = [
              "-opencode.provider.openai"
              "-opencode.provider.chatgpt"
            ];
            enabled_providers = [
              "openai"
              "anthropic"
              "moonshotai"
              "asgard-openrouter"
            ];
            providers =
              lib.mapAttrs
                (
                  _: provider:
                  provider
                  // {
                    settings = {
                      baseURL = "${cliproxy.baseUrl}/v1";
                      inherit (cliproxy) apiKey;
                      transport = "http";
                    };
                  }
                )
                {
                  openai = {
                    name = "Asgard / OpenAI";
                  };
                  anthropic = {
                    name = "Asgard / Claude";
                  };
                  moonshotai = {
                    name = "Asgard / Kimi";
                  };
                  # Not the built-in "openrouter", which would list OpenRouter's
                  # whole catalog; the gateway serves only these.
                  asgard-openrouter = {
                    name = "Asgard / OpenRouter";
                    package = "@opencode/ai/providers/openai-compatible";
                    models = {
                      deepseek-v4-1-flash = {
                        name = "DeepSeek V4.1 Flash";
                        modelID = "deepseek/deepseek-v4.1-flash-1214";
                        limit = {
                          context = 1048576;
                          output = 393216;
                        };
                        capabilities = {
                          tools = true;
                          input = [
                            "text"
                            "image"
                          ];
                          output = [ "text" ];
                          reasoning.supported = true;
                        };
                      };
                      qwen4-max = {
                        name = "Qwen4 Max";
                        modelID = "qwen/qwen4-max";
                        limit = {
                          context = 1000000;
                          output = 131072;
                        };
                        capabilities = {
                          tools = true;
                          input = [
                            "text"
                            "image"
                          ];
                          output = [ "text" ];
                          reasoning.supported = true;
                        };
                      };
                    };
                  };
                };
          };
        };

        antigravity-cli = {
          enable = true;
          package = direnvWrapped antigravityWithGateway "agy";
          context.AGENTS = agentInstructions;
          settings.modelProvider = "gemini";
        };

        t3code.package = pkgs.t3code.override {
          # Preserve project environments instead of using unwrapped providers.
          antigravity-cli = config.programs.antigravity-cli.package;
          claude-code = config.programs.claude-code.finalPackage;
          codex = config.programs.codex.package;
          opencode = config.programs.opencode.package;
          pi-coding-agent = direnvWrapped pkgs.pi-coding-agent "pi";
          gh = config.programs.gh.package;
          backendPort = 3773;
        };

        claude-code = {
          enable = true;
          package = direnvWrapped claudeWithGateway "claude";
          context = agentInstructions;
          settings = {
            model = "claude-opus-5-6";
            effortLevel = "high";
            env = claudeEnv;
            modelPicker.options = claudeGatewayModels;
            # ClickHouse archives every session; local transcripts only serve resume.
            cleanupPeriodDays = 14;
            autoMemoryEnabled = false;
            disableRemoteControl = true;
            enableAllProjectMcpServers = true;
            enableArtifact = false;
            permissions.defaultMode = "bypassPermissions";
            sandbox.enabled = false;
            skipDangerousModePermissionPrompt = true;
            attribution = {
              commit = "";
              pr = "";
              sessionUrl = false;
            };
          };
        };
      };

      home = {
        packages = [
          (direnvWrapped pkgs.pi-coding-agent "pi")
          slackCli
        ];

        file = {
          # Claude writes this file itself, so replace its mutable copy when
          # returning the settings to declarative management.
          "${config.home.homeDirectory}/.claude/settings.json".force = true;
          ".pi/agent/AGENTS.md".source = agentInstructions;
          ".pi/agent/models.json".text = builtins.toJSON (
            lib.recursiveUpdate piModels { providers = config.local.pi.providers; }
          );
        }
        # Codex ignores symlinked SKILL.md files, so link whole directories.
        // skillFilesIn ".agents/skills" false
        // skillFilesIn "${config.programs.claude-code.configDir}/skills" true;

        activation.piConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          config_file="$HOME/.pi/agent/settings.json"
          config_dir=$(dirname "$config_file")
          temp_file=$(mktemp)

          if [ -f "$config_file" ]; then
            ${lib.getExe pkgs.jq} \
              --arg npm ${lib.escapeShellArg (lib.getExe' pkgs.nodejs "npm")} '
              def package_source:
                if type == "string" then .
                elif type == "object" then (.source // "")
                else ""
                end;
              def is_cliproxy:
                package_source
                | test("^(npm:)?@router-for-me/pi-cliproxyapi-provider(@.*)?$|^/nix/store/[^/]+-pi-cliproxyapi-provider-[^/]+$");
              .npmCommand = [$npm]
              | .defaultProvider = "anthropic"
              | .defaultModel = "claude-opus-5-6"
              | .defaultThinkingLevel = "high"
              # Agent apps start Pi without a UI in fresh worktrees, where the
              # trust prompt cannot appear and repo skills would be skipped.
              | .defaultProjectTrust = "always"
              | .retry = ((.retry // {}) + {maxRetries: 6})
              # WebSocket handshakes have no model body for NetBird to authorize.
              | .transport = "sse"
              # The gateway now goes through models.json, not a provider package.
              | .packages = [(.packages // [])[] | select(is_cliproxy | not)]
            ' "$config_file" > "$temp_file"
          else
            ${lib.getExe pkgs.jq} -n \
              --arg npm ${lib.escapeShellArg (lib.getExe' pkgs.nodejs "npm")} '{
                npmCommand: [$npm],
                defaultProvider: "anthropic",
                defaultModel: "claude-opus-5-6",
                defaultThinkingLevel: "high",
                defaultProjectTrust: "always",
                retry: {maxRetries: 6},
                transport: "sse"
              }' > "$temp_file"
          fi

          if [ ! -f "$config_file" ] || ! cmp -s "$temp_file" "$config_file"; then
            $DRY_RUN_CMD mkdir -p "$config_dir"
            $DRY_RUN_CMD install -m 0600 "$temp_file" "$config_file"
          fi

          rm -f "$temp_file"
        '';
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot} = {
          directories = [
            ".claude"
            ".codex"
            ".gemini"
            ".pi"
            # V2 also writes cli.json and service credentials in the config
            # directory alongside Home Manager's declarative files.
            ".config/opencode"
            ".local/share/opencode"
            ".local/state/opencode"
            ".cache/slack-cli"
          ]
          ++ lib.optionals (!isWsl) [
            ".config/Codex"
            ".local/share/loc"
            ".local/state/loc"
          ];
          files = [
            ".claude.json"
          ];
        };
      };
    };
}
