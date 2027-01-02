{
  flake.modules.homeManager.agent-screen =
    { lib, pkgs, ... }:
    {
      # A hidden screen per agent session, to test desktop apps without touching
      # the user's own desktop. sway, because Hyprland cannot run without a
      # monitor.
      agents.mcpServers.desktop.command = lib.getExe pkgs.agent-screen;

      # For each screen with its apps. The screens also count towards app.slice,
      # which caps all agents together (modules/features/ai/t3code.nix).
      # systemd keeps an empty slice unless told otherwise.
      xdg.configFile."systemd/user/app-agentscreen-.slice.d/screen.conf".text = ''
        [Unit]
        StopWhenUnneeded=yes

        [Slice]
        MemoryMax=40%
        MemorySwapMax=0
      '';
    };
}
