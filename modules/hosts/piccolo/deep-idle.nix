{
  flake.modules.nixos.piccolo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Under load a core in PSCI power-down sometimes misses the interrupt
      # that should wake it. Every CPU then waits on it forever, and with the
      # network lock held the laptop drops off the network. On the charger the
      # cores stay in WFI, which takes the wakeup; on battery they power down
      # as before, so idle and suspend keep their power. The charger reads
      # back only once the audio DSP runs, and until then counts as plugged.
      deepIdle = pkgs.writeShellApplication {
        name = "piccolo-deep-idle";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          supplies=(/sys/class/power_supply/qcom-battmgr-{ac,usb,wls}/online)
          plugged=
          for _ in $(seq 60); do
            for online in "''${supplies[@]}"; do
              if state=$(cat "$online" 2>/dev/null); then
                if [[ $state == 1 ]]; then
                  plugged=1
                  break 2
                fi
                plugged=0
              fi
            done
            [[ -n $plugged ]] && break
            sleep 1
          done

          if [[ $plugged == 0 ]]; then
            disable=0
            echo "on battery: deep idle on"
          else
            disable=1
            echo "on the charger, or it did not read back: deep idle off"
          fi
          for state in /sys/devices/system/cpu/cpu*/cpuidle/state*; do
            [[ ''${state##*/} == state0 ]] && continue
            echo "$disable" >"$state/disable"
          done
        '';
      };
    in
    {
      services.udev.extraRules = ''
        SUBSYSTEM=="power_supply", KERNEL=="qcom-battmgr-ac|qcom-battmgr-usb|qcom-battmgr-wls", ACTION=="change", RUN+="${lib.getExe' config.systemd.package "systemctl"} --no-block restart piccolo-deep-idle.service"
      '';

      systemd.services.piccolo-deep-idle = {
        description = "Keep the cores out of deep idle on the charger";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe deepIdle;
        };
      };
    };
}
