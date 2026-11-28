{
  flake.modules.nixos.plymouth = { pkgs, ... }: {
    boot.plymouth = {
      enable = true;
      font = "${pkgs.geist-font}/share/fonts/truetype/Geist-Regular.ttf";
    };
  };
}
