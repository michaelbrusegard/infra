{ inputs, ... }: {
  hosts.piccolo = {
    system = "aarch64-linux";
    users = [ "michaelbrusegard" ];
    update = {
      role = "workstation";
      ssh = "piccolo";
    };
  };

  flake.modules.nixos.piccolo = {
    imports = with inputs.self.modules.nixos; [
      automatic-timezone
      desktop
      fleet
    ];

    home-manager.sharedModules = [ { local.fleet.enable = true; } ];

    system.stateVersion = "26.05";
  };
}
