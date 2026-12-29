{
  flake.modules.nixos.freddo =
    {
      pkgs,
      config,
      ...
    }:
    {
      boot = {
        initrd.availableKernelModules = [
          "ahci"
          "ehci_pci"
          "xhci_pci"
          "usb_storage"
          "uas"
          "usbhid"
          "sd_mod"
        ];
        # No Secure Boot: this firmware drops enrolled keys. It also ignores boot
        # entries and starts the fallback loader path.
        loader.systemd-boot = {
          enable = true;
          configurationLimit = 9;
        };
        # The laptop's panel would otherwise stay lit around the clock.
        kernelParams = [ "consoleblank=60" ];
      };

      hardware = {
        enableRedistributableFirmware = true;
        cpu.intel.updateMicrocode = true;
      };

      # The laptop runs with its lid closed.
      services.logind.settings.Login = {
        HandleLidSwitch = "ignore";
        HandleLidSwitchDocked = "ignore";
        HandleLidSwitchExternalPower = "ignore";
      };

      # In PATH so systemd finds mount.fuse.mergerfs.
      environment.systemPackages = [ pkgs.mergerfs ];

      # LUKS data drives, unlocked post-boot from the sops keyfile.
      # headless=yes never prompts; nofail lets boot proceed if a drive is absent.
      environment.etc.crypttab.text = ''
        freddo-d1 LABEL=freddo-d1-crypt ${config.secrets.luks.keyFile} nofail,headless=yes
        freddo-d2 LABEL=freddo-d2-crypt ${config.secrets.luks.keyFile} nofail,headless=yes
        freddo-d3 LABEL=freddo-d3-crypt ${config.secrets.luks.keyFile} nofail,headless=yes
      '';

      fileSystems = {
        "/mnt/disk1" = {
          device = "/dev/mapper/freddo-d1";
          fsType = "ext4";
          options = [
            "noatime"
            "nofail"
          ];
        };

        "/mnt/disk2" = {
          device = "/dev/mapper/freddo-d2";
          fsType = "ext4";
          options = [
            "noatime"
            "nofail"
          ];
        };

        "/mnt/disk3" = {
          device = "/dev/mapper/freddo-d3";
          fsType = "ext4";
          options = [
            "noatime"
            "nofail"
          ];
        };

        # mergerfs union, no RAID. category.create=ff fills disk1 before later
        # disks; add a drive via another /mnt/diskN branch + requires-mounts-for.
        "/srv/backup" = {
          device = "/mnt/disk1:/mnt/disk2:/mnt/disk3";
          fsType = "fuse.mergerfs";
          options = [
            "defaults"
            "allow_other"
            "use_ino"
            "cache.files=partial"
            "dropcacheonclose=true"
            "category.create=ff"
            "moveonenospc=true"
            "minfreespace=4G"
            "fsname=freddo-pool"
            "nofail"
            "x-systemd.requires-mounts-for=/mnt/disk1"
            "x-systemd.requires-mounts-for=/mnt/disk2"
            "x-systemd.requires-mounts-for=/mnt/disk3"
          ];
        };
      };
    };
}
