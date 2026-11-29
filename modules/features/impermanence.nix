{ inputs, ... }: {
  flake.modules.nixos.impermanence =
    {
      config,
      lib,
      users,
      ...
    }:
    let
      persistPath = "/persistent";

      baseDirectories = [
        "/root"
        "/var/lib/nixos"
        "/var/lib/systemd"
        "/var/log"
      ];

      # BlueZ keeps pairing link keys here; without it every boot forgets
      # paired devices.
      bluetoothDirectories = lib.optional config.hardware.bluetooth.enable {
        directory = "/var/lib/bluetooth";
        mode = "0700";
      };

      # dhcpcd generates a time-based DUID when none exists. A new DUID on every
      # boot leaves the ISP's DHCPv6 binding orphaned, so the WAN address and
      # delegated prefix stay gone until the old lease expires.
      dhcpcdDirectories = lib.optional config.networking.dhcpcd.enable {
        directory = "/var/lib/dhcpcd";
        user = "dhcpcd";
        group = "dhcpcd";
        mode = "0755";
      };

      # App-owned user state is colocated in the owning home-manager modules
      # (via the homePersistenceRoot guard). Only identity material and the
      # generic XDG user directories stay centralized here.
      userPersistence = {
        admin.files = [
          ".config/sops/age/keys.txt"
        ];
        michaelbrusegard = {
          directories = [
            "Desktop"
            "Documents"
            "Downloads"
            "Music"
            "Pictures"
            "Projects"
            "Public"
            "Templates"
            "Videos"
          ];
          files = [
            ".config/sops/age/keys.txt"
          ];
        };
      };

      persistedFiles = [
        "/etc/machine-id"
        "/etc/ssh/ssh_host_ed25519_key"
        "/etc/ssh/ssh_host_ed25519_key.pub"
      ];
    in
    {
      imports = [
        inputs.impermanence.nixosModules.impermanence
      ];

      environment.persistence.${persistPath} = {
        hideMounts = true;
        # GIO counts every bind mount as a system mount and refuses to trash on
        # one unless it is marked x-gvfs-trash. The home trash is on the tmpfs
        # root, so without this nothing in a persisted folder can be trashed.
        allowTrash = true;
        directories = baseDirectories ++ bluetoothDirectories ++ dhcpcdDirectories;
        files = persistedFiles;
        users = lib.filterAttrs (user: _: builtins.elem user users) userPersistence;
      };

      systemd.tmpfiles.rules = [
        "d /etc/ssh 0755 root root -"
        "z /etc/ssh/ssh_host_ed25519_key 0600 root root -"
        "z /etc/ssh/ssh_host_ed25519_key.pub 0644 root root -"
      ];

      sops.age.sshKeyPaths = [ "${persistPath}/etc/ssh/ssh_host_ed25519_key" ];
    };
}
