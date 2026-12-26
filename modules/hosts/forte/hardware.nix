{
  flake.modules.nixos.forte =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      chargeLimit = toString config.local.battery.chargeLimit;

      # power-profiles-daemon is the one the shell shows and changes, so it
      # also follows the charger: performance on AC, power saver on battery.
      # It sets the platform profile and the CPU's EPP together.
      profileForPower = pkgs.writeShellScript "profile-for-power" ''
        if [ "$(${lib.getExe' pkgs.coreutils "cat"} /sys/class/power_supply/ACAD/online 2>/dev/null)" = 1 ]; then
          profile=performance
        else
          profile=power-saver
        fi
        exec ${lib.getExe' pkgs.power-profiles-daemon "powerprofilesctl"} set "$profile"
      '';

      # The battery stops charging at the limit. It is set at every boot and
      # resume so it never depends on what the EC kept, with a timeout for an
      # EC that lost its battery methods (below).
      chargeLimitApply = pkgs.writeShellScript "forte-charge-limit" ''
        case "''${1:-post}" in
          post) ;;
          *) exit 0 ;;
        esac
        exec ${lib.getExe' pkgs.coreutils "timeout"} 3 ${lib.getExe pkgs.bash} -c 'echo ${chargeLimit} > /sys/class/power_supply/BAT1/charge_control_end_threshold'
      '';

      # The ASUS EC can lose the battery methods mid-session. Hibernating after
      # that point hangs before an image is written, so fail before entering S4.
      # A full power-off resets the EC.
      ecHealthCheck = pkgs.writeShellScript "forte-ec-health-check" ''
        if ! ${lib.getExe' pkgs.coreutils "timeout"} 3 ${lib.getExe' pkgs.coreutils "cat"} /sys/class/power_supply/BAT1/status >/dev/null 2>&1; then
          echo "ASUS EC battery methods are unavailable; refusing to hibernate. Power off fully to reset the EC." >&2
          exit 1
        fi
      '';

      hibernateDelay = 2 * 60 * 60;

      suspendThenHibernate = pkgs.writeShellApplication {
        name = "forte-suspend-then-hibernate";
        runtimeInputs = [
          pkgs.coreutils
          config.systemd.package
        ];
        text = builtins.readFile ./suspend-then-hibernate.sh;
      };

      sleepStats = pkgs.writeShellApplication {
        name = "sleep-stats";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gawk
          config.systemd.package
        ];
        text = builtins.readFile ./sleep-stats.sh;
      };

      # The keyboard's firmware dims its backlight after minutes without a key
      # and counts its Kana lock LED as input, so touchpad use sets it. The
      # report goes to hidraw because kanata grabs the keyboard's evdev
      # device, which drops LED writes from anyone else. It clears the other
      # lock bits as well; the keyboard has no lock LEDs to show them.
      keyboardLightOnTouchpad = pkgs.writers.writePython3 "keyboard-light-on-touchpad" { } (
        builtins.readFile ./keyboard-light-on-touchpad.py
      );

      # The touchpad (AMD GPIO 8) storms while wake-armed and can abort
      # hibernation.
      hibernateWakeupFix = pkgs.writeShellScript "forte-hibernate-wakeup-fix" ''
        case "''${SYSTEMD_SLEEP_ACTION:-$2}" in
          hibernate | hybrid-sleep) ;;
          *) exit 0 ;;
        esac
        touchpad=/sys/bus/i2c/devices/i2c-ASCF1A01:00/power/wakeup
        case "$1" in
          pre)
            echo disabled > "$touchpad" 2>/dev/null || :
            ;;
          post)
            echo enabled > "$touchpad" 2>/dev/null || :
            ;;
        esac
      '';
    in
    {
      security.protectKernelImage = lib.mkForce false;

      # RTX 5080 Laptop GPU. CUDA builds only compile kernels for this.
      nixpkgs.config.cudaCapabilities = [ "12.0" ];

      # btop reads the RTX 5080 through NVML, which it finds on the driver runpath.
      home-manager.sharedModules = [
        { programs.btop.package = pkgs.btop.override { cudaSupport = true; }; }
      ];

      boot = {
        initrd = {
          availableKernelModules = [
            "nvme"
            "xhci_pci"
            "usbhid"
            "usb_storage"
            "sd_mod"
          ];
          # The internal panel is on the AMD iGPU. Load it in initrd so Plymouth has
          # a real KMS device instead of briefly drawing on simpledrm and going black.
          kernelModules = [ "amdgpu" ];

          luks.devices = {
            crypted.crypttabExtraOpts = [ "tpm2-device=auto" ];
            crypted-swap.crypttabExtraOpts = [ "tpm2-device=auto" ];
          };
        };
        kernelModules = [ "kvm-amd" ];

        kernelParams = [
          "quiet"
          "nvidia-drm.modeset=1"
          # The RTC wakes s2idle only through the ACPI alarm, and
          # suspend-then-hibernate needs that wake to move on to hibernation.
          "rtc_cmos.use_acpi_alarm=1"
          # GPIO 16 is the firmware's RTX 5080 notification. It fires seconds
          # into every s2idle and wakes the laptop; the lid, power button,
          # keyboard and touchpad wake through other pins.
          "gpiolib_acpi.ignore_wake=AMDI0030:00@16"
        ];
        consoleLogLevel = 3;

        loader.systemd-boot.consoleMode = "2";
      };

      hardware = {
        enableRedistributableFirmware = true;
        cpu.amd.updateMicrocode = true;
        bluetooth.enable = true;

        graphics.enable = true;

        nvidia = {
          modesetting.enable = true;
          open = true;
          nvidiaSettings = true;
          powerManagement.finegrained = true;
          package = config.boot.kernelPackages.nvidiaPackages.production;
          prime = {
            offload = {
              enable = true;
              enableOffloadCmd = true;
            };
            amdgpuBusId = "PCI:101:0:0";
            nvidiaBusId = "PCI:100:0:0";
          };
        };
      };

      local = {
        # Render games on the RTX 5080 instead of the AMD iGPU (offload default).
        gaming.nvidiaOffload = true;

        hyprland = {
          lidSwitch.output = "eDP-1";

          monitors = [
            {
              output = "eDP-1";
              mode = "3840x2400@120";
              position = "0x0";
              scale = 2;
              bitdepth = 10;
              # The factory panel ICC drives color and overrides any `cm` preset, so
              # there is no `cm` here on purpose.
              icc = "${./H7606WW_1002_834C420E_CMDEF.icm}";
            }
            {
              output = "";
              mode = "preferred";
              position = "auto";
              scale = "auto";
            }
          ];
        };
      };

      services = {
        xserver.videoDrivers = [ "nvidia" ];
        # The charger's device stays active when it is plugged or unplugged,
        # so the profile is picked again on each change event instead.
        udev.extraRules = ''
          SUBSYSTEM=="power_supply", KERNEL=="ACAD", ACTION=="change", RUN+="${lib.getExe' config.systemd.package "systemctl"} --no-block start profile-for-power.service"
        '';
        power-profiles-daemon.enable = true;
        upower = {
          enable = true;
          # Leave enough charge to write the hibernation image, and use the path
          # covered by the forte-specific EC and wakeup safeguards. The levels
          # count the charge limit as full, as the bar does: hibernate at 5%.
          percentageCritical = config.local.battery.chargeLimit * 10 / 100;
          percentageAction = config.local.battery.chargeLimit * 5 / 100;
          criticalPowerAction = "Hibernate";
        };
        fwupd.enable = true;

        # Closing the lid locks + blanks the internal panel (handled in Hyprland
        # via local.hyprland.lidSwitch)
        logind.settings.Login = {
          HandleLidSwitch = "ignore";
          HandleLidSwitchExternalPower = "ignore";
          HandleLidSwitchDocked = "ignore";
        };
      };

      systemd = {
        sleep.settings.Sleep = {
          HibernateMode = "shutdown";
          HibernateDelaySec = hibernateDelay;
        };

        # The kernel logs the GPIO or IRQ that woke the machine.
        tmpfiles.rules = [ "w /sys/power/pm_debug_messages - - - - 1" ];

        services.charge-limit = {
          description = "Stop charging the battery at ${chargeLimit}%";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = chargeLimitApply;
          };
        };

        services.profile-for-power = {
          description = "Pick the power profile for the power source";
          wantedBy = [ "multi-user.target" ];
          after = [ "power-profiles-daemon.service" ];
          requires = [ "power-profiles-daemon.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = profileForPower;
          };
        };

        # The touchpad and keyboard come back with new nodes after a
        # hibernation, which ends the read and restarts the service.
        services.keyboard-light-on-touchpad = {
          description = "Light the keyboard while the touchpad is in use";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = keyboardLightOnTouchpad;
            Restart = "always";
            RestartSec = 5;
            DevicePolicy = "closed";
            DeviceAllow = [
              "char-input r"
              "char-hidraw w"
            ];
            NoNewPrivileges = true;
            PrivateNetwork = true;
            ProtectHome = true;
            ProtectSystem = "strict";
          };
        };

        services.systemd-hibernate.serviceConfig.ExecStartPre = "${ecHealthCheck}";
        services.systemd-hybrid-sleep.serviceConfig.ExecStartPre = "${ecHealthCheck}";
        services.systemd-suspend-then-hibernate.serviceConfig = {
          ExecStart = [
            ""
            "${lib.getExe suspendThenHibernate} ${toString hibernateDelay} ${config.systemd.package}/lib/systemd/systemd-sleep ${ecHealthCheck}"
          ];
          ExecStopPost = "${lib.getExe' config.systemd.package "systemctl"} thaw user.slice";
        };
      };

      environment = {
        etc."systemd/system-sleep/00-forte-hibernate-wakeup-fix".source = hibernateWakeupFix;
        etc."systemd/system-sleep/sleep-stats".source = lib.getExe sleepStats;
        etc."systemd/system-sleep/forte-charge-limit".source = chargeLimitApply;
        # amd-s2idle reports why s2idle did not reach hardware sleep.
        systemPackages = [ pkgs.amd-debug-tools ];
      };

      zramSwap = {
        enable = true;
        memoryPercent = 25;
      };
    };
}
