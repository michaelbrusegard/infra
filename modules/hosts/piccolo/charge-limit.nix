{
  flake.modules.nixos.piccolo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      chargeLimit = toString config.local.battery.chargeLimit;

      # The battery firmware on the audio DSP enforces the limit, but the
      # Yoga's device tree gives qcom_battmgr no cells to read it back from,
      # so it starts every boot at 0 and is set again. Writes fail until the
      # battery service is up. After that the driver puts the limit back
      # whenever the service restarts.
      applyChargeLimit = pkgs.writeShellApplication {
        name = "piccolo-charge-limit";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          threshold=/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold
          for _ in $(seq 60); do
            if echo ${chargeLimit} 2>/dev/null >"$threshold"; then
              exit 0
            fi
            sleep 1
          done
          echo "the battery did not take the ${chargeLimit}% charge limit" >&2
          exit 1
        '';
      };
    in
    {
      local.battery.chargeLimit = 80;

      systemd.services.charge-limit = {
        description = "Stop charging the battery at ${chargeLimit}%";
        wantedBy = [ "multi-user.target" ];
        after = [ "piccolo-dsps.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe applyChargeLimit;
        };
      };
    };
}
