{
  flake.modules.homeManager.local-llm =
    {
      config,
      lib,
      pkgs,
      osConfig,
      ...
    }:
    let
      cfg = config.local.llm;

      # llama.cpp's own default, and clear of the 8080 that dev servers take.
      port = 9931;
      url = "http://127.0.0.1:${toString port}";
      contextSize = 131072;
      maxOutput = 32768;

      # Weights are pinned in the store, so a switch leaves them on disk before
      # the network goes away.
      catalogue = {
        "qwen3.6-35b-a3b" = {
          name = "Qwen3.6 35B A3B";
          repo = "unsloth/Qwen3.6-35B-A3B-GGUF";
          rev = "a483e9e6cbd595906af30beda3187c2663a1118c";
          prefix = "Qwen3.6-35B-A3B";
          sha256 = {
            "Q8_0" = "d1a395809f65a43a13ad119eb4e7acdef1ac6d68120f39902c8ab96e72794a59";
            "UD-Q4_K_XL" = "707a55a8a4397ecde44de0c499d3e68c1ad1d240d1da65826b4949d1043f4450";
          };
          # The model card's thinking settings for precise coding.
          sampling = [
            "--temp"
            "0.6"
            "--top-p"
            "0.95"
            "--top-k"
            "20"
            "--min-p"
            "0"
          ];
        };
        "qwen3.8-27b" = {
          name = "Qwen3.8 27B";
          repo = "unsloth/Qwen3.8-27B-GGUF";
          rev = "4af51b3542f775b0a8e4b310bfb3f17e01c306c9";
          prefix = "Qwen3.8-27B";
          sha256 = {
            "UD-Q4_K_XL" = "2a5f3565f39cf885103da591182c1266da64745737b42b452fd3e675369f1211";
          };
          # The model card's thinking settings.
          sampling = [
            "--temp"
            "1.0"
            "--top-p"
            "0.95"
            "--top-k"
            "20"
            "--min-p"
            "0"
          ];
        };
      };

      models = lib.mapAttrs (
        id: quant:
        let
          entry = catalogue.${id};
        in
        entry
        // {
          file = pkgs.fetchurl {
            url = "https://huggingface.co/${entry.repo}/resolve/${entry.rev}/${entry.prefix}-${quant}.gguf";
            sha256 = entry.sha256.${quant};
          };
        }
      ) cfg.models;

      llamaCpp =
        if osConfig.hardware.nvidia.enabled or false then
          pkgs.llama-cpp.override { cudaSupport = true; }
        else
          pkgs.llama-cpp;

      # llama-swap starts a model's server on its first request and stops it
      # after 15 idle minutes, one model at a time. llama.cpp's own router keeps
      # a CUDA context open even when idle, which holds forte's dGPU awake.
      swapConfig = (pkgs.formats.yaml { }).generate "llama-swap.yaml" {
        # Reading a 37 GB file can take a while after a cold boot.
        healthCheckTimeout = 300;
        # Its stats monitor runs nvidia-smi in a loop, which holds the dGPU awake
        # just the same.
        performance.disabled = true;
        models = lib.mapAttrs (id: model: {
          inherit (model) name;
          cmd = lib.escapeShellArgs (
            [
              (lib.getExe' llamaCpp "llama-server")
              "--port"
              "\${PORT}"
              "--model"
              "${model.file}"
              "--alias"
              id
              "--ctx-size"
              (toString contextSize)
              # One prompt at a time gets the whole context.
              "--parallel"
              "1"
            ]
            ++ model.sampling
          );
          ttl = 900;
        }) models;
      };

      serve = [
        (lib.getExe pkgs.llama-swap)
        "-config"
        "${swapConfig}"
        "-listen"
        "127.0.0.1:${toString port}"
      ];
    in
    {
      options.local.llm.models = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        example = {
          "qwen3.6-35b-a3b" = "Q8_0";
        };
        description = "Models from the catalogue to serve, by ID, each with a pinned quantization that fits this machine.";
      };

      config = lib.mkIf (cfg.models != { }) {
        home.packages = [ llamaCpp ];

        systemd.user.services.llama-swap = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          Unit.Description = "Local language models";
          Service = {
            ExecStart = lib.escapeShellArgs serve;
            Restart = "on-failure";
          };
          Install.WantedBy = [ "default.target" ];
        };

        launchd.agents.llama-swap = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          enable = true;
          config = {
            ProgramArguments = serve;
            RunAtLoad = true;
            KeepAlive = true;
            # A background process type would get throttled GPU and CPU time.
            ProcessType = "Interactive";
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/llama-swap.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/llama-swap.log";
          };
        };

        # Pi's llama.cpp extension expects llama.cpp's own router.
        local.pi.providers.local = {
          name = "Local";
          baseUrl = "${url}/v1";
          api = "openai-completions";
          # llama-server takes no key, but Pi hides a provider without one.
          apiKey = "local";
          compat = {
            thinkingFormat = "qwen-chat-template";
            maxTokensField = "max_tokens";
          };
          models = lib.mapAttrsToList (id: model: {
            inherit id;
            inherit (model) name;
            reasoning = true;
            contextWindow = contextSize;
            maxTokens = maxOutput;
            cost = {
              input = 0;
              output = 0;
              cacheRead = 0;
              cacheWrite = 0;
            };
          }) models;
        };

        programs.opencode.settings = {
          enabled_providers = [ "local" ];
          providers.local = {
            name = "Local";
            package = "@opencode/ai/providers/openai-compatible";
            settings.baseURL = "${url}/v1";
            models = lib.mapAttrs (_: model: {
              inherit (model) name;
              limit = {
                context = contextSize;
                output = maxOutput;
              };
              capabilities = {
                tools = true;
                input = [ "text" ];
                output = [ "text" ];
                reasoning.supported = true;
              };
            }) models;
          };
        };

        # Vicinae's own built-in provider already has the ID "local".
        local.vicinae.aiProviders.llama = {
          type = "llama-cpp";
          fields = {
            name = "Local";
            inherit url;
          };
        };
      };
    };
}
