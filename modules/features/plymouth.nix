{
  flake.modules.nixos.plymouth = { pkgs, ... }: {
    boot.plymouth = {
      enable = true;
      font = "${pkgs.geist-font}/share/fonts/truetype/Geist-Regular.ttf";
      # Plymouth halves the canvas on HiDPI panels and upscales every image, so
      # the theme's 2x set would never be used. Draw in real pixels instead.
      extraConfig = ''
        DeviceScale=1
      '';
    };
  };
}
