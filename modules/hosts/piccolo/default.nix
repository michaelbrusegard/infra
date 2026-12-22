{ inputs, ... }: {
  hosts.piccolo = {
    system = "aarch64-linux";
    users = [ "michaelbrusegard" ];
    update = {
      role = "workstation";
      ssh = "piccolo";
    };
  };

  flake.modules.nixos.piccolo =
    { lib, ... }:
    {
      imports = with inputs.self.modules.nixos; [
        automatic-timezone
        desktop
        fleet
        watchdog
        yubikey-login
      ];

      home-manager.sharedModules = [
        {
          local.fleet.enable = true;
          local.t3code.serveAtBoot = true;
          # The OpenCloud client stays installed but only syncs when opened.
          xdg.autostart.entries = lib.mkForce [ ];
        }
      ];

      # Mostly used from the other machines, so T3 Code serves from boot
      # without a login.
      users.users.michaelbrusegard.linger = true;

      system.stateVersion = "26.05";
    };
}
