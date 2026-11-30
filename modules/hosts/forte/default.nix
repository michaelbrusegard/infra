{ inputs, ... }: {
  hosts.forte = {
    system = "x86_64-linux";
    users = [ "michaelbrusegard" ];
    update.role = "workstation";
  };

  flake.modules.nixos.forte = {
    imports = with inputs.self.modules.nixos; [
      automatic-timezone
      desktop
      dialpad
    ];

    local.battery.chargeLimit = 80;

    home-manager.sharedModules = [ { local.fleet.enable = true; } ];

    system.stateVersion = "26.05";
  };
}
