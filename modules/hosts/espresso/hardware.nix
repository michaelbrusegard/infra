{
  flake.modules.nixos.espresso =
    {
      config,
      lib,
      ...
    }:
    let
      hasNvidia = builtins.elem config.networking.hostName [
        "espresso-1"
        "espresso-2"
      ];
      hasDataDisks = builtins.elem config.networking.hostName [
        "espresso-1"
        "espresso-2"
      ];
    in
    {
      boot = {
        initrd.availableKernelModules = [
          "nvme"
          "xhci_pci"
          "ahci"
          "usbhid"
          "usb_storage"
          "sd_mod"
        ];
        kernelModules = [
          "kvm-amd"
          "nvme-tcp"
        ]
        ++ lib.optionals hasNvidia [
          "nvidia"
          "nvidia_modeset"
          "nvidia_drm"
        ];
        kernelParams = [
          "hugepagesz=2M"
          "hugepages=1024"
        ];

        initrd.luks.devices = {
          crypted.crypttabExtraOpts = [ "tpm2-device=auto" ];
        }
        // lib.optionalAttrs hasDataDisks {
          crypted-data1.crypttabExtraOpts = [ "tpm2-device=auto" ];
          crypted-data2.crypttabExtraOpts = [ "tpm2-device=auto" ];
        };
      };

      hardware = {
        enableRedistributableFirmware = true;
        cpu.amd.updateMicrocode = true;
        graphics.enable = true;
        nvidia = lib.mkIf hasNvidia {
          modesetting.enable = true;
          powerManagement.enable = false;
          open = false;
          package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
        };
        # The device plugin in gitops/espresso asks containerd for
        # k8s.device-plugin.nvidia.com/gpu=<uuid>. The spec it would write for
        # that name cannot describe a driver in the Nix store, so generate it
        # here under the same vendor.
        nvidia-container-toolkit = lib.mkIf hasNvidia {
          enable = true;
          device-name-strategy = "uuid";
          extraArgs = [ "--vendor=k8s.device-plugin.nvidia.com" ];
        };
      };

      services.xserver.videoDrivers = lib.mkIf hasNvidia [ "nvidia" ];
    };
}
