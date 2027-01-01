{
  flake.modules.homeManager.ai =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      options.agents.mcpServers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            freeformType = (pkgs.formats.json { }).type;
            options = {
              codex = lib.mkOption {
                inherit ((pkgs.formats.toml { })) type;
                default = { };
                description = "Settings only Codex reads, such as `tool_timeout_sec`.";
              };
              pi = lib.mkOption {
                inherit ((pkgs.formats.json { })) type;
                default = { };
                description = "Settings only Pi reads, such as `timeout`.";
              };
            };
          }
        );
        default = { };
        description = ''
          MCP servers for Claude Code, Codex, OpenCode, Antigravity and Pi, in
          the shape of {option}`programs.mcp.servers`. Codex reads them from
          /etc/codex/config.toml, which modules/features/codex.nix writes.
        '';
      };

      config = {
        # Codex's native image tool requires first-party provider metadata, so
        # every harness reaches the gateway's Images API through this server.
        agents.mcpServers.images = {
          command = lib.getExe pkgs.images;
          args = [ "serve" ];
          # A request may take the server's full 600 seconds; Codex and Pi
          # otherwise give up on a tool call after 60.
          codex.tool_timeout_sec = 660;
          pi.timeout = 660;
        };

        home = {
          packages = [ pkgs.images ];
          file.".pi/agent/mcp.json".text = builtins.toJSON {
            mcpServers = lib.mapAttrs (
              _: server:
              removeAttrs server [
                "codex"
                "pi"
              ]
              // server.pi
            ) config.agents.mcpServers;
          };
        };

        programs = {
          mcp = {
            enable = true;
            servers = lib.mapAttrs (
              _: server:
              removeAttrs server [
                "codex"
                "pi"
              ]
            ) config.agents.mcpServers;
          };
          antigravity-cli.enableMcpIntegration = true;
          claude-code.enableMcpIntegration = true;
          opencode.enableMcpIntegration = true;
        };
      };
    };
}
