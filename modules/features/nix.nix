{ inputs, ... }:
let
  common = { lib, ... }: {
    nix = {
      optimise.automatic = true;

      registry = {
        # mkForce wins over nixos/modules/misc/nixpkgs-flake.nix which
        # auto-sets `to.path` from the active pkgs (different store path on
        # leggero because nixos-raspberrypi pins its own nixpkgs).
        nixpkgs.to = lib.mkForce {
          type = "path";
          path = inputs.nixpkgs.outPath;
        };
        nixpkgs-unstable.flake = inputs.nixpkgs-unstable;
      };

      settings = {
        accept-flake-config = true;
        builders-use-substitutes = true;
        extra-experimental-features = [
          "nix-command"
          "flakes"
        ];

        substituters = [
          "https://cache.nixos.org?priority=10"
          "https://nix-community.cachix.org?priority=20"
          "https://nixos-raspberrypi.cachix.org?priority=30"
          "https://hyprland.cachix.org?priority=40"
          "https://cache.numtide.com?priority=70"
        ];

        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
          "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
          "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
          "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        ];
      };
    };

    nixpkgs.config.allowUnfree = true;
    nixpkgs.overlays = [ inputs.self.overlays.default ];
  };
in
{
  flake.modules.nixos.nix =
    { config, lib, ... }:
    {
      imports = [ common ];
      nix = {
        daemonCPUSchedPolicy = "idle";
        daemonIOSchedClass = "idle";
        settings = lib.mkMerge [
          {
            allowed-users = [ "@wheel" ];
            trusted-users = [ "@wheel" ];
          }
          # No other cache has CUDA builds, so without this forte compiles
          # llama.cpp's kernels for every GPU generation, for over an hour.
          (lib.mkIf config.hardware.nvidia.enabled {
            substituters = [ "https://cache.nixos-cuda.org?priority=50" ];
            trusted-public-keys = [ "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" ];
          })
        ];
      };
      users.mutableUsers = false;
    };

  flake.modules.darwin.nix =
    { lib, pkgs, ... }:
    {
      imports = [ common ];

      # The builder holds its 16 GB even when idle, so it runs only on demand:
      # Nix reaches it over ssh, this proxy starts it and waits for sshd, and
      # the builder powers itself off once no build has connected for a while.
      launchd.daemons.linux-builder.serviceConfig = {
        KeepAlive = lib.mkForce false;
        RunAtLoad = lib.mkForce false;
      };
      environment.etc."ssh/ssh_config.d/099-linux-builder-on-demand.conf".text = ''
        Host linux-builder
          ProxyCommand ${pkgs.writeShellScript "linux-builder-proxy" ''
            PATH=/usr/bin:/bin
            ready() { [ "$(nc -w 2 localhost 31022 </dev/null 2>/dev/null | head -c 4)" = SSH- ]; }
            for _ in $(seq 180); do
              ready && exec nc localhost 31022
              # A no-op while it runs. Repeated in case it was still shutting down.
              launchctl kickstart system/org.nixos.linux-builder 2>/dev/null
              sleep 1
            done
            echo "linux-builder did not start within 3 minutes" >&2
            exit 1
          ''}
      '';

      nix = {
        gc.interval = {
          Weekday = 0;
          Hour = 0;
          Minute = 0;
        };
        settings = {
          allowed-users = [ "@admin" ];
          trusted-users = [ "@admin" ];
        };
        # Apple's hypervisor runs ARM Linux natively but not x86, so the builder
        # is ARM and emulates only x86 builds instead of a whole x86 machine. A
        # changed config is built by the running builder, so a new Mac starts
        # without `config` and adds it once the stock builder runs.
        linux-builder = {
          enable = true;
          config = { pkgs, ... }: {
            boot.binfmt.emulatedSystems = [ "x86_64-linux" ];
            # Powers off after 15 minutes without an ssh connection, which Nix
            # holds open for the whole of every build.
            systemd.services.idle-poweroff = {
              path = [ pkgs.iproute2 ];
              serviceConfig.Type = "oneshot";
              script = ''
                stamp=/run/idle-poweroff
                if [ ! -e $stamp ] || [ -n "$(ss -Htn state established '( sport = :22 )')" ]; then
                  touch $stamp
                elif [ $(( $(date +%s) - $(stat -c %Y $stamp) )) -ge 900 ]; then
                  systemctl poweroff
                fi
              '';
            };
            systemd.timers.idle-poweroff = {
              wantedBy = [ "timers.target" ];
              timerConfig.OnUnitActiveSec = "1min";
              timerConfig.OnBootSec = "1min";
            };
            virtualisation = {
              cores = 8;
              darwin-builder = {
                diskSize = 64 * 1024;
                memorySize = 16384;
              };
            };
          };
          systems = [
            "aarch64-linux"
            "x86_64-linux"
          ];
          # Each build gets all 8 cores, so 8 at once ran 16 GB out of memory
          # building piccolo's kernel next to its C++ packages.
          maxJobs = 2;
          speedFactor = 2;
        };
      };
    };
}
