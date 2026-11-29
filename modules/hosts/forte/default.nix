{ inputs, ... }: {
  hosts.forte = {
    system = "x86_64-linux";
    users = [ "michaelbrusegard" ];
  };

  flake.modules.nixos.forte = {
    imports = with inputs.self.modules.nixos; [
      automatic-timezone
      desktop
      dialpad
    ];

    local.battery.chargeLimit = 80;

    system.stateVersion = "26.05";
  };
}
