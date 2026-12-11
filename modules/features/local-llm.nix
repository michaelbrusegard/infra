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
      # the network goes away. Each quantization lists its files in the repo; a
      # split model is served from its first one.
      catalogue = {
        "qwen4-35b-a3b" = {
          name = "Qwen4 35B A3B";
          repo = "unsloth/Qwen4-35B-A3B-GGUF";
          rev = "3260a77d6f04ad2a5b227b1915b6a1d148140fad";
          # The second file is the n-gram embedding, a third of the weights.
          files = {
            "UD-Q6_K_XL" = {
              "UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00001-of-00002.gguf" =
                "106ea147064cf7844dd3c078c294542cdf71280bb71cd9fed33a3cfebbf41f33";
              "UD-Q6_K_XL/Qwen4-35B-A3B-UD-Q6_K_XL-00002-of-00002.gguf" =
                "537fac733dd303202d4d13e517fd27eb0726b4e6452a45ae6540fa5db067ba0e";
            };
            "UD-Q4_K_XL" = {
              "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf" =
                "df7f699db92f4950ec820c89925eb40d912ea6a4c3f0388610b37ffe8a9421e6";
              "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf" =
                "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4";
            };
          };
          args = [
            # The model card's thinking settings.
            "--temp"
            "1.0"
            "--top-p"
            "0.95"
            "--top-k"
            "20"
            "--min-p"
            "0"
            # Read the n-gram embedding from the SSD as needed rather than
            # holding it in GPU memory or RAM.
            "--load-mode"
            "mmap"
            "--lazy-mode"
            "on"
            "-ot"
            "per_layer_token_embd=CPU"
            # The model drafts its own next tokens. Unsloth found deeper drafts
            # slower.
            "--spec-type"
            "draft-mtp"
            "--spec-draft-n-max"
            "2"
          ];
        };
        "qwen3.8-27b" = {
          name = "Qwen3.8 27B";
          repo = "unsloth/Qwen3.8-27B-GGUF";
          rev = "4af51b3542f775b0a8e4b310bfb3f17e01c306c9";
          files = {
            "UD-Q4_K_XL" = {
              "Qwen3.8-27B-UD-Q4_K_XL.gguf" = "2a5f3565f39cf885103da591182c1266da64745737b42b452fd3e675369f1211";
            };
          };
          # The model card's thinking settings.
          args = [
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
          files = entry.files.${quant};
          directory = pkgs.linkFarm "${id}-${quant}" (
            lib.mapAttrsToList (path: sha256: {
              name = baseNameOf path;
              path = pkgs.fetchurl {
                url = "https://huggingface.co/${entry.repo}/resolve/${entry.rev}/${path}";
                inherit sha256;
              };
            }) files
          );
        in
        entry
        // {
          file = "${directory}/${baseNameOf (lib.head (lib.attrNames files))}";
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
        # Reading 30 GB of weights can take a while after a cold boot.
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
              model.file
              "--alias"
              id
              "--ctx-size"
              (toString contextSize)
              # One prompt at a time gets the whole context.
              "--parallel"
              "1"
            ]
            ++ model.args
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
          "qwen4-35b-a3b" = "UD-Q6_K_XL";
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

        # T3 lists Pi's models on its own; this pins the local ones in the
        # picker on the machines that serve them.
        local.t3code.policy.settings.favorites.value = lib.mkAfter (
          map (id: {
            provider = "pi";
            model = "local/${id}";
          }) (lib.attrNames models)
        );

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
