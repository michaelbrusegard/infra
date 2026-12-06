{
  flake.modules.nixos.binfmt =
    { lib, pkgs, ... }:
    {
      # Run and build for the other architecture of the fleet.
      boot.binfmt.emulatedSystems = lib.remove pkgs.stdenv.hostPlatform.system [
        "aarch64-linux"
        "x86_64-linux"
      ];
    };
}
