let
  inherit (import ./theme/_palette.nix) colors accent;
in
{
  flake.modules.homeManager.folio =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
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
