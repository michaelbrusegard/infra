{
  flake.modules.nixos.freddo = {
    disko.devices = {
      # Unencrypted: the TPM 1.2 chip cannot unlock it unattended. The backup
      # drives are encrypted; see hardware.nix.
      disk.main = {
        type = "disk";
        device = "/dev/disk/by-id/ata-SAMSUNG_MZ7TE128HMGR-000H1_S1BDNSAG305582";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              priority = 1;
              name = "ESP";
              start = "1M";
              end = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            root = {
              size = "100%";
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/persistent";
                mountOptions = [ "noatime" ];
                postMountHook = ''
                  persistent="$(findmnt -n -o TARGET --source "$device")"
                  mkdir -p "$persistent/nix"
                  rootMnt="$(dirname "$persistent")"
                  mkdir -p "$rootMnt/nix"
                  mount --bind "$persistent/nix" "$rootMnt/nix"
                '';
              };
            };
          };
        };
      };

      nodev."/" = {
        fsType = "tmpfs";
        mountOptions = [
          "defaults"
          "mode=755"
        ];
      };
    };

    fileSystems = {
      "/persistent".neededForBoot = true;

      "/nix" = {
        neededForBoot = true;
        depends = [ "/persistent" ];
        device = "/persistent/nix";
        fsType = "none";
        options = [ "bind" ];
      };
    };
  };
}
