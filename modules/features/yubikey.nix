{
  flake.modules.homeManager.yubikey =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.yubikey-manager ];
    };
}
