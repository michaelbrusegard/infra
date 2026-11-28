{
  flake.modules.nixos.fonts = { pkgs, ... }: {
    fonts = {
      packages = with pkgs; [
        noto-fonts-color-emoji
        corefonts
        geist-font
        source-serif
        nerd-fonts.geist-mono
      ];
      fontconfig.defaultFonts = {
        sansSerif = [ "Geist" ];
        serif = [ "Source Serif 4" ];
        monospace = [ "GeistMono Nerd Font" ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  };

  flake.modules.darwin.fonts = { pkgs, ... }: {
    fonts.packages = with pkgs; [
      geist-font
      source-serif
      nerd-fonts.geist-mono
    ];
  };
}
