{
  flake.modules.nixos.yubikey = {
    programs.yubikey-touch-detector.enable = true;
  };

  flake.modules.homeManager.yubikey =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.yubikey-manager ];
    };
}
