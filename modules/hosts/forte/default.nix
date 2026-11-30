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

    # The root is a tmpfs, and agents clone whole repositories into /tmp. Keep
    # it on disk instead of in RAM and swap, emptied at boot as before.
    environment.persistence."/persistent".directories = [
      {
        directory = "/tmp";
        mode = "1777";
      }
    ];
    boot.tmp.cleanOnBoot = true;

    home-manager.sharedModules = [
      { local.fleet.enable = true; }
      # Caches rebuilt on every boot took gigabytes of RAM on the tmpfs root.
      (
        { homePersistenceRoot, ... }:
        {
          home.persistence.${homePersistenceRoot}.directories = [ ".cache" ];
        }
      )
    ];

    system.stateVersion = "26.05";
  };
}
