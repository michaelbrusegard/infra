let
  # Codex reads /etc/codex/config.toml as its lowest-priority layer, so these
  # defaults apply to every Codex client while ~/.codex/config.toml stays
  # Codex's own file for project trust and TUI state.
  codex =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      gateway = "https://ai.asgard.michaelbrusegard.com";
      # The servers every other harness gets, from modules/features/ai/mcp.nix.
      mcpServers = lib.mergeAttrsList (
        lib.mapAttrsToList (_: home: home.agents.mcpServers or { }) config.home-manager.users
      );
    in
    {
      environment.etc."codex/config.toml".source = (pkgs.formats.toml { }).generate "codex-config.toml" {
        # Codex is the reviewer harness; Claude Code writes the code.
        model = "gpt-6.2-sol";
        model_reasoning_effort = "high";
        model_provider = "cliproxy";
        model_providers.cliproxy = {
          name = "Asgard";
          base_url = "${gateway}/v1";
          model_catalog_url = "${gateway}/v1/models";
          # A non-secret placeholder that enables API-key model discovery:
          # NetBird authenticates the device and injects the upstream credential.
          experimental_bearer_token = "netbird";
          wire_api = "responses";
          requires_openai_auth = false;
          # Each turn sends only new input instead of the whole conversation.
          # NetBird cannot see a socket's messages, so it admits one only while
          # no policy restricts models; otherwise Codex falls back to SSE.
          supports_websockets = true;
          supports_standalone_web_search = true;
        };
        approval_policy = "never";
        sandbox_mode = "danger-full-access";
        # Codex otherwise runs every command in a login shell, where macOS's
        # /etc/profile puts Apple's tools ahead of the project's dev shell.
        allow_login_shell = false;
        # macOS ties a keychain "Always Allow" to the exact unsigned binary, and
        # every Nix rebuild or app-server update makes a new one, so the keychain
        # prompt would return each time. Keep MCP OAuth tokens in
        # ~/.codex/.credentials.json instead.
        mcp_oauth_credentials_store = "file";
        features.api_key_model_discovery = true;
        features.memories = false;
        # Codex's built-in browser and desktop automation, which T3 lists as
        # tools too. Retired along with open-browser-use and open-computer-use.
        features.browser_use = false;
        features.browser_use_external = false;
        features.computer_use = false;
        mcp_servers = lib.mapAttrs (_: server: removeAttrs server [ "codex" ] // server.codex) mcpServers;
        memories = {
          generate_memories = false;
          use_memories = false;
        };
        # Send OpenAI no metrics or /feedback uploads, and keep no prompt history.
        # Session rollouts stay: resume needs them and Codex has no switch for them.
        analytics.enabled = false;
        feedback.enabled = false;
        # Statsig is the exporter behind those metrics, sent to ab.chatgpt.com.
        otel.metrics_exporter = "none";
        history.persistence = "none";
      };
    };
in
{
  flake.modules.nixos.codex = codex;
  flake.modules.darwin.codex = codex;
}
