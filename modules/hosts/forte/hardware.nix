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
      # asusd only follows its platform profile for fans and EPP.
      profileForPower = pkgs.writeShellScript "profile-for-power" ''
        if [ "$(${lib.getExe' pkgs.coreutils "cat"} /sys/class/power_supply/ACAD/online 2>/dev/null)" = 1 ]; then
          profile=performance
        else
          profile=power-saver
        fi
        exec ${lib.getExe' pkgs.power-profiles-daemon "powerprofilesctl"} set "$profile"
      '';

      setKbdBacklightLow = pkgs.writeShellScript "set-kbd-backlight-low" ''
        echo 1 > /sys/class/leds/asus::kbd_backlight/brightness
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

      sleepStats = pkgs.writeShellApplication {
        name = "sleep-stats";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gawk
          config.systemd.package
        ];
        text = builtins.readFile ./sleep-stats.sh;
      };

      # Hibernate quirks: the touchpad (AMD GPIO 8) storms while wake-armed and
      # can abort hibernation, and the ITE aura controller keeps its sleep breathing
      # animation after resume until a USB re-attach re-initialises it.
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
            for d in /sys/bus/usb/devices/*; do
              [ "$(cat "$d/idVendor" 2>/dev/null)" = 0b05 ] || continue
              [ "$(cat "$d/idProduct" 2>/dev/null)" = 19b6 ] || continue
              echo 0 > "$d/authorized" 2>/dev/null || :
              sleep 1
              echo 1 > "$d/authorized" 2>/dev/null || :
            done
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
              scale = 1;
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
        # The built-in keyboard reports its bottom row by PC position: Ctrl,
        # Win, Alt, AltGr. Kanata expects Mac meaning, as the QMK boards send,
        # so swap Win and Alt and make AltGr the right Cmd: Control, Option, Cmd.
        udev.extraHwdb = ''
          evdev:input:b0003v0B05p19B6*
           KEYBOARD_KEY_700e2=leftmeta
           KEYBOARD_KEY_700e3=leftalt
           KEYBOARD_KEY_700e6=rightmeta
        '';
        asusd = {
          enable = true;
          auraConfigs."19b6".text = ''
            (
                config_name: "aura_19b6.ron",
                brightness: Low,
                current_mode: Static,
                builtins: {
                    Static: (
                        mode: Static,
                        zone: r#None,
                        colour1: (
                            r: 255,
                            g: 255,
                            b: 255,
                        ),
                        colour2: (
                            r: 0,
                            g: 0,
                            b: 0,
                        ),
                        speed: Med,
                        direction: Right,
                    ),
                },
                multizone_on: false,
                enabled: (
                    states: [
                        (
                            zone: Keyboard,
                            boot: true,
                            awake: true,
                            sleep: false,
                            shutdown: false,
                        ),
                    ],
                ),
            )
          '';
          asusdConfig.text = ''
            (
                charge_control_end_threshold: ${chargeLimit},
                base_charge_control_end_threshold: ${chargeLimit},
                disable_nvidia_powerd_on_battery: true,
                ac_command: "",
                bat_command: "",
                platform_profile_linked_epp: true,
                platform_profile_on_battery: Quiet,
                change_platform_profile_on_battery: false,
                platform_profile_on_ac: Performance,
                change_platform_profile_on_ac: false,
                profile_quiet_epp: Power,
                profile_balanced_epp: BalancePower,
                profile_custom_epp: Performance,
                profile_performance_epp: Performance,
                ac_profile_tunings: {},
                dc_profile_tunings: {},
                armoury_settings: {},
            )
          '';
        };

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
        # Plain suspend only for now: the EC check runs when a sleep starts,
        # and suspend-then-hibernate would hibernate an hour later without it.
        sleep.settings.Sleep = {
          HibernateMode = "shutdown";
          AllowSuspendThenHibernate = false;
        };

        # The kernel logs the GPIO or IRQ that woke the machine.
        tmpfiles.rules = [ "w /sys/power/pm_debug_messages - - - - 1" ];

        services."systemd-backlight@leds:asus::kbd_backlight".serviceConfig = {
          ExecStart = lib.mkForce [
            ""
            "${setKbdBacklightLow}"
          ];
          ExecStop = lib.mkForce (lib.getExe' pkgs.coreutils "true");
        };

        # asus-shutdown ignores SIGTERM until logind announces a shutdown and ships
        # with SendSIGKILL=no, so a switch that restarts it can never stop it and
        # the new instance refuses to start next to the old one. Its work happens
        # on PrepareForShutdown, before units are stopped, so pick up changes at
        # boot and let systemd kill an instance stopped by asusd's PartOf.
        services.asus-shutdown = {
          restartIfChanged = false;
          serviceConfig.SendSIGKILL = true;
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

        services.systemd-hibernate.serviceConfig.ExecStartPre = "${ecHealthCheck}";
        services.systemd-hybrid-sleep.serviceConfig.ExecStartPre = "${ecHealthCheck}";
      };

      environment = {
        etc."systemd/system-sleep/00-forte-hibernate-wakeup-fix".source = hibernateWakeupFix;
        etc."systemd/system-sleep/sleep-stats".source = lib.getExe sleepStats;
        # amd-s2idle reports why s2idle did not reach hardware sleep.
        systemPackages = [ pkgs.amd-debug-tools ];
      };

      zramSwap = {
        enable = true;
        memoryPercent = 25;
      };
    };
}
