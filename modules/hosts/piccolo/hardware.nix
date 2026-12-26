{
  # Lenovo Yoga Slim 7x (14Q8X9, 83ED), Snapdragon X Elite X1E-78-100. The
  # Snapdragon setup follows Omarchy's install/hardware/qualcomm and
  # install/hardware/lenovo/yoga-slim7x.sh.
  flake.modules.nixos.piccolo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Battery, audio and USB-C hang off the audio DSP. Either DSP can appear
      # late or fail its first start, so both are tried until they run.
      startDsps = pkgs.writeShellApplication {
        name = "piccolo-start-dsps";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          adsp=0
          cdsp=0
          shopt -s nullglob
          # The compute DSP cannot start without its device tree blob, which
          # linux-firmware only ships from 20261124 on.
          cdspBlob=(/run/current-system/firmware/qcom/x1e80100/LENOVO/83ED/cdsp_dtbs.elf*)
          ((''${#cdspBlob[@]})) || cdsp=1
          for _ in $(seq 30); do
            for state in /sys/class/remoteproc/remoteproc*/state; do
              remoteproc=''${state%/state}
              [[ -r $remoteproc/firmware ]] || continue
              firmware=$(tr -d '\0\n' <"$remoteproc/firmware")
              case "$firmware" in
                *qcadsp*) ((adsp)) && continue ;;
                *qccdsp*) ((cdsp)) && continue ;;
                *) continue ;;
              esac
              if [[ $(<"$state") == running ]] || echo start >"$state"; then
                case "$firmware" in
                  *qcadsp*) adsp=1 ;;
                  *) cdsp=1 ;;
                esac
                echo "started $firmware"
              fi
            done
            ((adsp && cdsp)) && exit 0
            sleep 1
          done
          ((adsp)) || { echo "the audio DSP did not start" >&2; exit 1; }
          echo "the compute DSP did not start" >&2
        '';
      };

      # The lid line glitches whenever the chip leaves its deepest sleep state,
      # which reads as the lid opening and wakes a suspend started with the
      # lid open within minutes. An open lid has no opening to wait for, so it
      # wakes nothing until the resume. A closed lid keeps its wakeup.
      lidWake = pkgs.writeShellScript "piccolo-lid-wake" ''
        wakeup=/sys/devices/platform/gpio-keys/power/wakeup
        marker=/run/piccolo-lid-wake-off
        if [[ $1 == pre && ''${SYSTEMD_SLEEP_ACTION:-$2} == suspend ]]; then
          closed=$(${lib.getExe' config.systemd.package "busctl"} --timeout=5 get-property \
            org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed || :)
          if [[ $closed == "b false" && $(<"$wakeup") == enabled ]]; then
            echo disabled >"$wakeup"
            touch "$marker"
          fi
        elif [[ $1 == post && -e $marker ]]; then
          echo enabled >"$wakeup"
          rm -f "$marker"
        fi
      '';
    in
    {
      # The firmware hands Linux no device tree, so each boot image carries this
      # one (secure-boot.nix).
      hardware.deviceTree.name = "qcom/x1e80100-lenovo-yoga-slim7x.dtb";

      boot = {
        # Linux reaches the EFI variables through QSEECOM, which the installer
        # may lack. The firmware starts the fallback loader instead.
        loader.efi.canTouchEfiVariables = lib.mkForce false;

        kernelParams = [
          "quiet"
          # Keep the display and I/O clocks and power domains up until their
          # drivers load.
          "clk_ignore_unused"
          "pd_ignore_unused"
          "arm64.nopauth"
          # The SPSS TPM registers about 10 s into the initrd, and systemd cannot
          # see it through the firmware on a device-tree boot, so the disk
          # unlock waits for it rather than asking for the passphrase.
          "systemd.tpm2_wait=1"
          # In passthrough the keyboard, touchpad and touchscreen read back
          # empty descriptors and never appear.
          "iommu.passthrough=0"
          # The display driver takes over from the firmware's framebuffer, and
          # the boot splash and keyboard stay on the laptop's console.
          "initcall_blacklist=simpledrm_platform_driver_init"
          "console=tty0"
          # Omarchy boots its 7.x kernels with these two. Unpacking the initrd
          # in the background races its early mounts, so Plymouth exits and the
          # disk unlock prompt falls back to text. And with Plymouth on the VT,
          # systemd's console size query can go unanswered, leaving about one
          # boot in ten black at "Starting Switch Root".
          "initramfs_async=0"
          "systemd.tty.term.console=dumb"
        ];
        consoleLogLevel = 3;

        # Realtek's driver switches the RTL8159 USB Ethernet adapter to its
        # vendor mode, where the link resets and stops passing traffic within
        # minutes on the USB-C ports. Its standard CDC-NCM mode needs no driver
        # of Realtek's.
        blacklistedKernelModules = [ "r8152" ];

        initrd = {
          # The disk, keyboard and panel have to work before the disk unlocks.
          # Omarchy's list for the X1 laptops: the platform drivers, the panel
          # and GPU, and the USB-C display chain the display driver waits for.
          availableKernelModules = [
            # Omarchy's config builds these as modules too, and mkinitcpio finds
            # them on the running system. Without the clock controller, the
            # PMIC and the NVMe's fixed regulator nothing in the disk's chain
            # probes, and when the 10 s probe deadline lets the interconnect and
            # power domains drop their boot votes, the laptop resets.
            "gcc-x1e80100"
            "tcsrcc-x1e80100"
            "qcom-spmi-pmic"
            "fixed"
            "phy-snps-eusb2"
            "phy-qcom-eusb2-repeater"
            "nvme"
            "phy_qcom_qmp_pcie"
            "pinctrl-x1e80100"
            "qnoc-x1e80100"
            "spmi-pmic-arb"
            "pinctrl-spmi-gpio"
            "i2c-qcom-geni"
            "reset-gpio"
            "gpio-shared-proxy"
            "qcom_hwspinlock"
            "smem"
            "smp2p"
            "socinfo"
            "nvmem_qfprom"
            "nvmem_qcom-spmi-sdam"
            "qcom-cpucp-mbox"
            "pci-pwrctrl-pwrseq"
            "pwrseq-qcom-wcn"
            "dwc3-qcom"
            "rtc-pm8xxx"
            "qcom-pon"
            "pm8941-pwrkey"
            "icc-bwmon"
            "qcom_tsens"
            "qcom-spmi-temp-alarm"
            "msm"
            "dispcc_x1e80100"
            "gpucc_x1e80100"
            "phy_qcom_edp"
            "panel_edp"
            "panel_samsung_atna33xc20"
            "pwm_bl"
            "leds_qcom_lpg"
            "qcom_pbs"
            "phy_qcom_qmp_combo"
            "qrtr"
            "qcom_pd_mapper"
            "pmic_glink"
            "pmic_glink_altmode"
            "ps883x"
            "gpio_sbu_mux"
            "phy_nxp_ptn3222"
            "i2c-hid-of"
          ];
          # Omarchy names these with mkinitcpio's `?`, which passes over one the
          # kernel builds in or lacks. The same goes for NixOS's defaults, made
          # for its own kernel config.
          allowMissingModules = true;
          # The GPU's microcode and the board-signed zap shader, requested once
          # when the display driver loads.
          extraFirmwarePaths = [
            "qcom/gen70500_sqe.fw"
            "qcom/gen70500_gmu.bin"
            "qcom/x1e80100/LENOVO/83ED/qcdxkmsuc8380.mbn"
          ];

          luks.devices = {
            crypted.crypttabExtraOpts = [ "tpm2-device=auto" ];
            crypted-swap.crypttabExtraOpts = [ "tpm2-device=auto" ];
          };
        };
      };

      hardware = {
        # Holds the Yoga's DSP, GPU and video firmware under qcom/x1e80100/LENOVO/83ED.
        enableRedistributableFirmware = true;
        bluetooth.enable = true;
        graphics.enable = true;
      };

      local.hyprland = {
        lidSwitch.output = "eDP-1";

        monitors = [
          {
            output = "eDP-1";
            mode = "2944x1840@90";
            position = "0x0";
            scale = 1.6;
          }
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = "auto";
          }
        ];
      };

      services = {
        # The built-in keyboard reports its bottom row by PC position: Ctrl, Fn,
        # Win, Alt, AltGr and Copilot in place of the right Ctrl. Kanata expects
        # Mac meaning, as the QMK boards send, so swap Win and Alt and make
        # AltGr the right Cmd: Control, Option, Cmd. Fn never reaches Linux.
        udev.extraHwdb = ''
          evdev:input:b0018v048Dp8987*
           KEYBOARD_KEY_700e2=leftmeta
           KEYBOARD_KEY_700e3=leftalt
           KEYBOARD_KEY_700e6=rightmeta
        '';
        power-profiles-daemon.enable = true;
        upower = {
          enable = true;
          # Hibernation is off, see systemd.sleep below.
          criticalPowerAction = "PowerOff";
        };
        fwupd.enable = true;

        # Closing the lid locks and blanks the panel (local.hyprland.lidSwitch).
        logind.settings.Login = {
          HandleLidSwitch = "ignore";
          HandleLidSwitchExternalPower = "ignore";
          HandleLidSwitchDocked = "ignore";
        };
      };

      systemd = {
        # Resuming from hibernation restarts the laptop: the fixes for its PCIe,
        # DSPs, pins and Bluetooth are still on their way into the kernel.
        sleep.settings.Sleep = {
          AllowHibernation = false;
          AllowHybridSleep = false;
          AllowSuspendThenHibernate = false;
        };

        # After the initrd unlocks the disk with the TPM, the SRK setup's first
        # command, sent as the audio DSP boots, never completes: the SPSS driver
        # waits out its 120 s and leaves the TPM unusable until reboot. Nothing
        # here needs the SRK; the initrd keeps its TPM for the unlock.
        tpm2.enable = false;

        # The laptop has frozen solid with nothing in the log. No storage rebuilds
        # stall it as they do the servers, so it need not wait their ten minutes.
        settings.Manager.RuntimeWatchdogSec = lib.mkForce "1min";

        # The kernel feeds its random pool from the TPM, which stops answering
        # hours after boot and then logs an error every 10 s. The firmware's own
        # generator does not depend on it.
        tmpfiles.rules = [ "w /sys/class/misc/hw_random/rng_current - - - - smccc_trng" ];

        services.piccolo-dsps = {
          description = "Start the audio and compute DSPs";
          wantedBy = [ "multi-user.target" ];
          # Started rather than waited for: the retries ran 31 s, and the login
          # sat on a black screen until multi-user.target was reached.
          serviceConfig = {
            Type = "exec";
            ExecStart = lib.getExe startDsps;
          };
        };
      };

      # The kernel has no NMI watchdog on this chip and refuses the write, which
      # would fail systemd-sysctl.
      boot.kernel.sysctl."kernel.nmi_watchdog" = lib.mkForce null;

      environment.etc."systemd/system-sleep/piccolo-lid-wake".source = lidWake;

      zramSwap = {
        enable = true;
        memoryPercent = 25;
      };
    };
}
