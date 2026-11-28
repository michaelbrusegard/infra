{
  flake.modules.nixos.console = { pkgs, ... }: {
    console = {
      enable = true;
      keyMap = "us";
      font = "${pkgs.geist-mono-console}/share/consolefonts/geist-mono.psf";
      # OLED black: a true black background and grey shades in place of hues,
      # brightest for the text.
      colors = [
        "000000"
        "a4a4a4"
        "b6b6b6"
        "cecece"
        "8d8d8d"
        "9b9b9b"
        "b0b0b0"
        "ececec"
        "505050"
        "a4a4a4"
        "b6b6b6"
        "cecece"
        "8d8d8d"
        "9b9b9b"
        "b0b0b0"
        "ffffff"
      ];
    };
  };
}
