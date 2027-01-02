{
  flake.modules.homeManager.ghostty =
    { lib, pkgs, ... }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;

      keybinds = [
        "super+c=copy_to_clipboard"
        "super+v=paste_from_clipboard"
        "super+equal=increase_font_size:1"
        "super+minus=decrease_font_size:1"
        "super+0=reset_font_size"
        "super+q=quit"
        "super+n=new_window"
        "super+t=new_tab"
        "super+w=close_surface"
        "super+shift+w=close_tab"
        "super+backslash=new_split:down"
        "super+shift+backslash=new_split:right"
        "super+h=goto_split:left"
        "super+j=goto_split:down"
        "super+k=goto_split:up"
        "super+l=goto_split:right"
        "super+z=toggle_split_zoom"
        "ctrl+tab=next_tab"
        "ctrl+shift+tab=previous_tab"
        "super+shift+bracket_left=previous_tab"
        "super+shift+bracket_right=next_tab"
        "super+shift+p=move_tab:-1"
        "super+shift+n=move_tab:1"
      ]
      ++ map (n: "super+${toString n}=goto_tab:${toString n}") (lib.range 1 8)
      ++ [
        "super+9=last_tab"
        "super+f=start_search"
        "super+r=reload_config"

        # Mac text editing for the shell: Cmd+arrows go to the line's ends
        # and Cmd+Backspace clears the line, Option moves and deletes by
        # word.
        "super+left=csi:H"
        "super+right=csi:F"
        "super+backspace=text:\\x15"
        "alt+left=esc:b"
        "alt+right=esc:f"
        "alt+backspace=text:\\x1b\\x7f"
        "alt+delete=esc:d"
      ];

      keyNames = {
        super = "Cmd";
        ctrl = "Ctrl";
        alt = "Option";
        shift = "Shift";
        equal = "=";
        minus = "−";
        backslash = "\\";
        bracket_left = "[";
        bracket_right = "]";
        left = "←";
        right = "→";
        backspace = "Backspace";
        delete = "Delete";
        tab = "Tab";
      };
      actionNames = {
        copy_to_clipboard = "Copy";
        paste_from_clipboard = "Paste";
        "increase_font_size:1" = "Bigger text";
        "decrease_font_size:1" = "Smaller text";
        reset_font_size = "Reset text size";
        quit = "Quit";
        new_window = "New window";
        new_tab = "New tab";
        close_surface = "Close split";
        close_tab = "Close tab";
        "new_split:down" = "Split below";
        "new_split:right" = "Split right";
        "goto_split:left" = "Go to the split on the left";
        "goto_split:down" = "Go to the split below";
        "goto_split:up" = "Go to the split above";
        "goto_split:right" = "Go to the split on the right";
        toggle_split_zoom = "Zoom the split";
        next_tab = "Next tab";
        previous_tab = "Previous tab";
        "move_tab:-1" = "Move the tab left";
        "move_tab:1" = "Move the tab right";
        last_tab = "Last tab";
        start_search = "Find";
        reload_config = "Reload the config";
        "csi:H" = "Start of the line";
        "csi:F" = "End of the line";
        "text:\\x15" = "Delete the line";
        "esc:b" = "Back a word";
        "esc:f" = "Forward a word";
        "text:\\x1b\\x7f" = "Delete the word before";
        "esc:d" = "Delete the word after";
      };
      describe =
        action:
        let
          tab = builtins.match "goto_tab:([0-9]+)" action;
        in
        actionNames.${action} or (if tab != null then "Go to tab ${builtins.head tab}" else action);
      shortcut =
        bind:
        let
          parts = builtins.match "([^=]+)=(.*)" bind;
          keys = lib.splitString "+" (builtins.head parts);
        in
        lib.nameValuePair (lib.concatMapStringsSep "+" (k: keyNames.${k} or (lib.toUpper k)) keys) (
          describe (builtins.elemAt parts 1)
        );
    in
    {
      local.shortcuts.ghostty = {
        name = "Ghostty";
        class = "^com\\.mitchellh\\.ghostty$";
        keys = lib.listToAttrs (map shortcut keybinds);
      };

      programs.ghostty = {
        enable = true;
        package = if isDarwin then pkgs.ghostty-bin else pkgs.ghostty;
        # The macOS release bundle ships no bat syntax.
        installBatSyntax = isLinux;
        clearDefaultKeybinds = true;
        settings = {
          # The login shell is bash, for agents.
          command = lib.getExe pkgs.zsh;
          font-family = "GeistMono Nerd Font";
          font-size = 15;
          font-feature = [
            "-calt"
            "-liga"
            "-dlig"
          ];
          window-padding-x = 0;
          window-padding-y = 0;

          # Super is Cmd on macOS, and the remap below puts it on the Cmd key on
          # Linux, so one set of bindings serves both.
          keybind = keybinds;
        }
        // lib.optionalAttrs isLinux {
          window-decoration = "none";
          # Kanata sends Ctrl from the Cmd key and Super from the Control key.
          # Swapping them back gives the shell a real Ctrl from Control, as on
          # macOS. Remaps do not chain, so the pair is a swap.
          key-remap = [
            "ctrl=super"
            "super=ctrl"
          ];
        }
        // lib.optionalAttrs isDarwin {
          macos-titlebar-style = "hidden";
          quit-after-last-window-closed = true;
        };
      };

      home.sessionVariables.TERMINAL = "ghostty";

      xdg.terminal-exec = lib.mkIf isLinux {
        enable = true;
        settings.default = [ "com.mitchellh.ghostty.desktop" ];
      };
    };
}
