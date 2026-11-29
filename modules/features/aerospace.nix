{
  flake.modules.darwin.aerospace =
    {
      config,
      ...
    }:
    let
      home = config.users.users.${config.system.primaryUser}.home;
      inherit (import ./theme/_windows.nix) gaps;
    in
    {
      services = {
        aerospace = {
          enable = true;
          settings = {
            config-version = 2;

            gaps = {
              # Hyprland pads every window by the inner gap, so neighbours sit two
              # of them apart; AeroSpace's inner gap is the whole space between.
              inner = {
                horizontal = 2 * gaps.inner;
                vertical = 2 * gaps.inner;
              };
              outer = {
                left = gaps.outer;
                bottom = gaps.outer;
                top = gaps.outer;
                right = gaps.outer;
              };
            };

            persistent-workspaces = [
              "1"
              "2"
              "3"
              "4"
              "5"
              "6"
              "7"
              "8"
              "9"
            ];
            on-focused-monitor-changed = [ "move-mouse monitor-lazy-center" ];
            on-window-detected = [
              {
                "if".app-name-regex-substring = "^(Calculator|Archive Utility)$";
                run = "layout floating";
              }
              {
                "if".app-id = "com.apple.iphonesimulator";
                run = "layout floating";
              }
              {
                "if".app-name-regex-substring = "^qemu-system-aarch64$";
                run = "layout floating";
              }
              {
                "if".app-name-regex-substring = "^Ardia$";
                run = "move-node-to-workspace 2";
              }
              {
                "if".app-name-regex-substring = "^T3 Code.*$";
                run = "move-node-to-workspace 1";
              }
              {
                "if".app-name-regex-substring = "^Bulwark$";
                run = "move-node-to-workspace 3";
              }
              {
                "if".app-name-regex-substring = "^(Messages|FaceTime|Discord|Slack|Signal)$";
                run = "move-node-to-workspace 5";
              }
              {
                "if".app-name-regex-substring = "^OrcaSlicer$";
                run = "move-node-to-workspace 6";
              }
              {
                "if".app-name-regex-substring = "^(Music|Photos|Feishin)$";
                run = "move-node-to-workspace 7";
              }
            ];

            mode.main.binding = {
              alt-h = "focus left";
              alt-j = "focus down";
              alt-k = "focus up";
              alt-l = "focus right";

              alt-shift-h = "move left";
              alt-shift-j = "move down";
              alt-shift-k = "move up";
              alt-shift-l = "move right";

              alt-1 = "workspace --auto-back-and-forth 1";
              alt-2 = "workspace --auto-back-and-forth 2";
              alt-3 = "workspace --auto-back-and-forth 3";
              alt-4 = "workspace --auto-back-and-forth 4";
              alt-5 = "workspace --auto-back-and-forth 5";
              alt-6 = "workspace --auto-back-and-forth 6";
              alt-7 = "workspace --auto-back-and-forth 7";
              alt-8 = "workspace --auto-back-and-forth 8";
              alt-9 = "workspace --auto-back-and-forth 9";

              alt-shift-1 = "move-node-to-workspace --focus-follows-window 1";
              alt-shift-2 = "move-node-to-workspace --focus-follows-window 2";
              alt-shift-3 = "move-node-to-workspace --focus-follows-window 3";
              alt-shift-4 = "move-node-to-workspace --focus-follows-window 4";
              alt-shift-5 = "move-node-to-workspace --focus-follows-window 5";
              alt-shift-6 = "move-node-to-workspace --focus-follows-window 6";
              alt-shift-7 = "move-node-to-workspace --focus-follows-window 7";
              alt-shift-8 = "move-node-to-workspace --focus-follows-window 8";
              alt-shift-9 = "move-node-to-workspace --focus-follows-window 9";

              alt-0 = "layout floating tiling";

              # A running Ghostty opens another window; otherwise launching it opens
              # the first one.
              alt-enter = "exec-and-forget osascript -e 'tell application \"Ghostty\"' -e 'if running then new window' -e 'activate' -e 'end tell'";
              alt-b = "exec-and-forget /usr/bin/open -a Ardia";
              alt-f = "exec-and-forget /usr/bin/open ${home}";

              alt-minus = "resize smart -40";
              alt-equal = "resize smart +40";
            };
          };
        };
      };
    };
}
