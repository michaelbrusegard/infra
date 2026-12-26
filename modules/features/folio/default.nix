let
  inherit (import ../theme/_palette.nix) colors accent;
in
{
  # Folio opens servers (the NetBird machines, sftp:// typed in the path bar)
  # through GVfs, and without its daemon every such mount fails.
  flake.modules.nixos.folio = {
    services.gvfs.enable = true;
  };

  flake.modules.homeManager.folio =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
      # From Folio's README, in physical keys: Folio's Ctrl is the Cmd key.
      local.shortcuts.folio = {
        name = "Folio";
        class = "^folio";
        keys = {
          "H / J / K / L" = "Move, as the arrows";
          "G G / Shift+G" = "First or last item";
          "V" = "Select while moving, until V or Escape";
          "D D" = "Move to the trash";
          "Y / X / P" = "Copy, cut, paste";
          "U" = "Undo";
          "Space" = "Preview";
          "Backspace" = "Up a folder";
          "Cmd+L" = "Type a path";
          "/" = "Search here and below";
          "Cmd+C" = "Copy";
          "Cmd+X" = "Cut";
          "Cmd+V" = "Paste";
          "F2" = "Rename";
          "Delete" = "Move to the trash";
          "Cmd+Shift+N" = "New folder";
          "Cmd+P" = "Pin the folder";
          "Cmd+N" = "New window";
          "Cmd+Option+N" = "Split the window";
          "Cmd+1" = "Column view";
          "Cmd+2" = "List view";
          "Cmd+3" = "Grid view";
          "Option+Return" = "Open with, rename, share and more";
          "Tab" = "Sidebar, panes and details";
          "?" = "Every other shortcut";
        };
      };

      home = {
        packages = [ pkgs.folio ];
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [ ".config/folio" ];
      };

      # Show in Folder. The system bus has it too, through the portal list in
      # xdg-portal; this keeps it working on a host without that.
      dbus.packages = [ pkgs.folio ];

      xdg = {
        mimeApps.defaultApplications."inode/directory" = [ "folio.desktop" ];

        # A plugin here replaces the packaged one of the same id: the Tailnet
        # section goes, and NetBird's machines take its place. LocalSend's Share
        # entry goes through the bar, which holds the port the app would need.
        dataFile = {
          "folio/plugins/tailscale/manifest.json".text = builtins.toJSON { folio = 1; };
          "folio/plugins/netbird".source = ./netbird-plugin;
          "folio/plugins/localsend".source = ./localsend-plugin;
        };

        # Folio takes its colours from the current Omarchy theme. Only the keys
        # it reads; it derives the rest from these.
        stateFile."omarchy/current/theme/colors.toml".text = ''
          accent = "${colors.${accent}}"
          background = "${colors.base}"
          dark_background = "${colors.mantle}"
          lighter_background = "${colors.surface0}"
          foreground = "${colors.text}"
          red = "${colors.red}"
          yellow = "${colors.yellow}"
          blue = "${colors.blue}"
          magenta = "${colors.pink}"
          cyan = "${colors.teal}"
          orange = "${colors.peach}"
        '';
      };
    };
}
