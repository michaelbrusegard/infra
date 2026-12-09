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
      ];

      home-manager.sharedModules = [
        {
          local.fleet.enable = true;
          # The OpenCloud client stays installed but only syncs when opened.
          xdg.autostart.entries = lib.mkForce [ ];
        }
      ];

      system.stateVersion = "26.05";
    };
}
