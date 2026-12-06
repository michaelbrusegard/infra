{
  flake.modules.nixos.piccolo = {
    disko.devices = {
      disk = {
        disk1 = {
          type = "disk";
          # The laptop has a single M.2 slot, so the name never moves.
          device = "/dev/nvme0n1";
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
              # Sized to hibernate the 32 GB of RAM, which stays off until
              # Snapdragon resume works (hardware.nix).
              swap = {
                priority = 2;
                name = "swap";
                size = "36G";
                content = {
                  type = "luks";
                  name = "crypted-swap";
                  settings = {
                    allowDiscards = true;
                    bypassWorkqueues = true;
                  };
                  passwordFile = "/tmp/secret.key";
                  content = {
                    type = "swap";
                    resumeDevice = true;
                  };
                };
              };
              root = {
                size = "100%";
                content = {
                  type = "luks";
                  name = "crypted";
                  settings = {
                    allowDiscards = true;
                    bypassWorkqueues = true;
                  };
                  passwordFile = "/tmp/secret.key";
                  content = {
                    type = "btrfs";
                    extraArgs = [
                      "-f"
                      "-L"
                      "piccolo"
                    ];
                    subvolumes = {
                      "/persistent" = {
                        mountpoint = "/persistent";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                      "/nix" = {
                        mountpoint = "/nix";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                    };
                  };
                };
              };
            };
          };
        };
      };

      nodev = {
        "/" = {
          fsType = "tmpfs";
          mountOptions = [
            "defaults"
            "mode=755"
          ];
        };
      };
    };

    fileSystems = {
      "/persistent".neededForBoot = true;
      "/nix".neededForBoot = true;
    };
  };
}
