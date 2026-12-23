{
  flake.modules.nixos.ristretto =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      # A chip's sensor slot (hwmonN) follows the order drivers load in, and
      # the GPU's registers after fancontrol starts at boot. So the config
      # names each chip, and the service waits for all of them, the GPU too,
      # and writes in the slots they have on this boot.
      chips = {
        board = "devices/platform/nct6775.656";
        cpu = "devices/pci0000:00/0000:00:18.3";
        gpu = "devices/pci0000:00/0000:00:03.1/0000:0a:00.0/0000:0b:00.0/0000:0c:00.0";
      };
      # With no display connected the GPU runtime-suspends, and its sensors
      # then answer busy instead of waking it, which fancontrol treats as
      # fatal. A suspended GPU does no work, so it counts as cool.
      gpuTemp = pkgs.writeShellScript "gpu-temp" ''
        for hwmon in /sys/class/hwmon/hwmon*; do
          if [ "$(readlink -f "$hwmon/device")" = /sys/${chips.gpu} ]; then
            if temp=$(cat "$hwmon/temp2_input" 2>/dev/null); then
              echo "$temp"
              exit 0
            fi
            if [ "$(cat "$hwmon/device/power/runtime_status")" = suspended ]; then
              echo 30000
              exit 0
            fi
          fi
        done
        exit 1
      '';
      # The case holds the heat of both, and the board's own sensor lags behind.
      chassisTemp = pkgs.writeShellScript "chassis-temp" ''
        set -eu
        gpu=$(${gpuTemp})
        cpu=$(cat /sys/${chips.cpu}/hwmon/hwmon*/temp1_input)
        echo $(((cpu + gpu) / 2))
      '';
      template = pkgs.writeText "fancontrol.conf" config.hardware.fancontrol.config;
      fancontrol = pkgs.writeShellScript "fancontrol" ''
        set -eu
        resolve() {
          for hwmon in /sys/class/hwmon/hwmon*; do
            if [ "$(readlink -f "$hwmon/device")" = "/sys/$2" ]; then
              slot=''${hwmon##*/}
              edits+=(-e "s#(^|[ =])$1/#\1$slot/#g")
              devpath+=" $slot=$2"
              devname+=" $slot=$(cat "$hwmon/name")"
              return 0
            fi
          done
          echo "waiting for the $1 sensors at /sys/$2" >&2
          return 1
        }
        for _ in $(seq 60); do
          edits=() devpath="" devname=""
          if ${
            lib.concatStringsSep " && " (lib.mapAttrsToList (name: path: "resolve ${name} ${path}") chips)
          }; then
            {
              echo "DEVPATH=''${devpath# }"
              echo "DEVNAME=''${devname# }"
              sed -E "''${edits[@]}" ${template}
            } > "$RUNTIME_DIRECTORY/fancontrol.conf"
            exec ${lib.getExe' pkgs.lm_sensors "fancontrol"} "$RUNTIME_DIRECTORY/fancontrol.conf"
          fi
          sleep 1
        done
        exit 1
      '';
    in
    {
      # protectKernelImage (set globally in modules/nixos/security.nix) disables
      # hibernation; relax it here so resume-from-disk works.
      security.protectKernelImage = lib.mkForce false;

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
          "nct6775"
          "ddcci_backlight"
        ];
        extraModulePackages = with config.boot.kernelPackages; [ ddcci-driver ];

        kernelParams = [ "quiet" ];
        consoleLogLevel = 3;

        initrd.luks.devices = {
          crypted1.crypttabExtraOpts = [ "tpm2-device=auto" ];
          crypted2.crypttabExtraOpts = [ "tpm2-device=auto" ];
          crypted-swap.crypttabExtraOpts = [ "tpm2-device=auto" ];
        };
      };

      systemd.sleep.settings.Sleep.HibernateMode = "shutdown";

      # btop reads the RX 6800 XT through ROCm SMI.
      home-manager.sharedModules = [
        { programs.btop.package = pkgs.btop.override { rocmSupport = true; }; }
      ];

      hardware = {
        enableRedistributableFirmware = true;
        cpu.amd.updateMicrocode = true;
        bluetooth.enable = true;
        graphics = {
          enable = true;
          extraPackages = [ pkgs.mesa.opencl ];
        };
        i2c.enable = true;

        fancontrol = {
          enable = true;
          # Fan 1 is all chassis fans. That includes the fan underneath the power supply, the fan at the back of the case and the two fans on top of the case.
          # Fan 2 is the two CPU fans behind the radiator.
          # Fan 3 is the two GPU fans at the bottom of the case.
          # The curves match Windows (windows/programs/fancontrol): 20% at 40 °C,
          # rising to 100% at 80 °C, or 80% for the chassis.
          config = ''
            INTERVAL=10
            FCTEMPS=board/pwm1=!${chassisTemp} board/pwm2=cpu/temp1_input board/pwm3=!${gpuTemp}
            FCFANS=board/pwm1=board/fan1_input board/pwm2=board/fan2_input board/pwm3=board/fan3_input
            MINTEMP=board/pwm1=40 board/pwm2=40 board/pwm3=40
            MAXTEMP=board/pwm1=80 board/pwm2=80 board/pwm3=80
            MINSTART=board/pwm1=100 board/pwm2=100 board/pwm3=100
            MINSTOP=board/pwm1=51 board/pwm2=51 board/pwm3=51
            MINPWM=board/pwm1=51 board/pwm2=51 board/pwm3=51
            MAXPWM=board/pwm1=204 board/pwm2=255 board/pwm3=255
            AVERAGE=board/pwm1=1 board/pwm2=1 board/pwm3=1
          '';
        };
      };

      systemd.services.fancontrol.serviceConfig = {
        ExecStart = lib.mkForce fancontrol;
        RuntimeDirectory = "fancontrol";
      };
      local.hyprland.monitors = [
        {
          output = "DP-1";
          mode = "3440x1440@144";
          position = "0x0";
          scale = 1;
          bitdepth = 10;
        }
        {
          output = "DP-3";
          mode = "2560x1440@144";
          position = "3440x0";
          scale = 1;
          bitdepth = 10;
        }
      ];

      environment.variables.RUSTICL_ENABLE = "radeonsi";

      zramSwap = {
        enable = true;
        memoryPercent = 25;
      };

      environment.systemPackages = with pkgs; [
        lm_sensors
        pciutils
      ];
    };
}
