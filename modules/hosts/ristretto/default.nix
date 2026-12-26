{ inputs, ... }: {
  hosts.ristretto = {
    system = "x86_64-linux";
    users = [ "michaelbrusegard" ];
    update = {
      role = "workstation";
      ssh = "ristretto";
      check = "ristretto-check";
    };
  };

  flake.modules.nixos.ristretto = {
    imports = with inputs.self.modules.nixos; [
      desktop
      fleet
      gaming
      watchdog
      yubikey-login
    ];

    home-manager.sharedModules = [
      {
        local.fleet.enable = true;
        local.t3code.serveAtBoot = true;
      }
    ];

    # Mostly used from the other machines, so T3 Code serves from boot
    # without a login.
    users.users.michaelbrusegard.linger = true;

    time.timeZone = "Europe/Oslo";

    system.stateVersion = "25.11";
  };
}
