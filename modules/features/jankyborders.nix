let
  inherit (import ./theme/_palette.nix) colors;
  inherit (import ./theme/_windows.nix) border;
  argb = name: "0xff${builtins.substring 1 6 colors.${name}}";
in
{
  flake.modules.darwin.jankyborders = {
    services.jankyborders = {
      enable = true;
      hidpi = true;
      # Follows each window's own macOS corner radius; JankyBorders has no radius setting.
      style = "round";
      active_color = argb border.active;
      inactive_color = argb border.inactive;
      # Below the window, its shadow darkens the border; above, it sits on
      # top like Hyprland's. The stroke is centred on the window's edge.
      order = "above";
      width = 1.0 * border.width;
    };
  };
}
