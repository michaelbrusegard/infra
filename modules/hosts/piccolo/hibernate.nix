{
  flake.modules.nixos.piccolo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      systemctl = lib.getExe' config.systemd.package "systemctl";
      sleepServices = [
        "systemd-hibernate.service"
        "systemd-hybrid-sleep.service"
        "systemd-suspend-then-hibernate.service"
      ];
      percent = share: config.local.battery.chargeLimit * share / 100;

      drivers = lib.getExe (
        pkgs.writeShellApplication {
          name = "piccolo-hibernate-drivers";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.kmod
            config.systemd.package
          ];
          text = builtins.readFile ./hibernate-drivers.sh;
        }
      );

      # After a failed hibernation systemd leaves the drivers' unit running, so
      # it is stopped here. After a resume it is stopping already.
      recover = pkgs.writeShellScript "piccolo-hibernate-recover" ''
        [[ $1 == post && ''${SYSTEMD_SLEEP_ACTION:-$2} == *hibernate* ]] || exit 0
        ${systemctl} is-active --quiet piccolo-hibernate.service || exit 0
        ${lib.getExe' config.systemd.package "systemd-run"} --quiet --no-block --collect --on-active=10 \
          --unit=piccolo-hibernate-recover ${systemctl} --no-block stop piccolo-hibernate.service
      '';
    in
    {
      # Would put `nohibernate` on the kernel command line.
      security.protectKernelImage = lib.mkForce false;

      systemd = {
        # Only a hibernation asked for, or a battery about to run out, until
        # resuming has proven itself here.
        sleep.settings.Sleep = {
          AllowHybridSleep = false;
          AllowSuspendThenHibernate = false;
        };

        # Its own unit, not a sleep hook: those run once user.slice is frozen,
        # and the sound card cannot go while a frozen PipeWire holds it. The
        # timeouts cover every wait in the script running out.
        services.piccolo-hibernate = {
          description = "Unload the DSP and Wi-Fi drivers around hibernation";
          before = sleepServices;
          requiredBy = sleepServices;
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${drivers} pre";
            ExecStop = "${drivers} post";
            TimeoutStartSec = 300;
            TimeoutStopSec = 300;
          };
        };
      };

      environment.etc."systemd/system-sleep/piccolo-hibernate-recover".source = recover;

      # The levels count the charge limit as full, as the bar does.
      services.upower = {
        percentageCritical = percent 10;
        percentageAction = percent 5;
        criticalPowerAction = "Hibernate";
      };
    };
}
