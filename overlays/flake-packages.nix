inputs: _: prev:
let
  inherit (prev.stdenv.hostPlatform) system;
in
{
  inherit (inputs.hyprland.packages.${system}) hyprland xdg-desktop-portal-hyprland;
  inherit (inputs.llm-agents.packages.${system}) antigravity-cli claude-code codex;
  opencode = inputs.llm-agents.packages.${system}.opencode2;
  pi-coding-agent = inputs.llm-agents.packages.${system}.pi;
  slack-cli = inputs.slack-cli.packages.${system}.default;
  tstack-skills = prev.callPackage ../packages/tstack-skills { src = inputs.tstack; };
  t3code = prev.callPackage ../packages/t3code {
    # The flake builds no ARM Linux package; ../packages/t3code/unwrapped.nix does.
    unwrapped =
      inputs.t3code.packages.${system}.t3-code or (prev.callPackage ../packages/t3code/unwrapped.nix { });
  };
}
