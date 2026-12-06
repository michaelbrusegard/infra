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
    ];

    home-manager.sharedModules = [ { local.fleet.enable = true; } ];

    time.timeZone = "Europe/Oslo";

    system.stateVersion = "25.11";
  };
}
