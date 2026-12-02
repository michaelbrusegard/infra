let
  # The root side of fleet on a workstation: `fleet-host plan` builds main for
  # this machine and `fleet-host apply` switches to the plan reviewed from the
  # bar, so a controller can update the workstation over ssh. On NixOS the
  # switch is guarded: it rolls back unless the controller confirms over a new
  # connection, and `fleet-host restart` restarts it once nothing is switching.
  helper =
    class:
    {
      config,
      lib,
      pkgs,
      name,
      users,
      ...
    }:
    let
      darwin = class == "darwin";
      path = "/run/current-system/sw/bin/fleet-host";
      stateDir = "/var/lib/fleet-host";

      # The workstation's own GitHub key, which root may read anyway. Fetches
      # still go only through `fleet git-ssh`, which allows nothing but reading
      # the two repositories.
      gitKey = config.home-manager.users.${lib.head users}.secrets.ssh.gitKeyFile;

      knownHosts = pkgs.writeText "github-known-hosts" ''
        github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
        github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
        github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
      '';

      # Run as root from sudo, so nothing of the caller's reaches git or nix:
      # not the working directory, whose .git/config git would trust because
      # SUDO_UID owns it, nor the environment, nor any user git config.
      rootEnv = {
        HOME = if darwin then "/var/root" else "/root";
        USER = "root";
        LOGNAME = "root";
        NIX_REMOTE = "daemon";
        GIT_CONFIG_NOSYSTEM = "1";
        GIT_CONFIG_GLOBAL = "/dev/null";
        GIT_SSH_COMMAND = "${lib.getExe pkgs.fleet} git-ssh";
        GIT_SSH_VARIANT = "ssh";
        FLEET_DEPLOY_KEY_INFRA = gitKey;
        FLEET_DEPLOY_KEY_SECRETS = gitKey;
        FLEET_KNOWN_HOSTS = toString knownHosts;
        FLEET_ATTRIBUTE =
          if darwin then
            "darwinConfigurations.${name}.system"
          else
            "nixosConfigurations.${name}.config.system.build.toplevel";
        FLEET_PLATFORM = class;
        FLEET_HOST_STATE = stateDir;
        FLEET_NIX_ENV = "${config.nix.package}/bin/nix-env";
        PATH = "${
          lib.makeBinPath (
            [
              config.nix.package
              pkgs.coreutils
              pkgs.git
              pkgs.nvd
              pkgs.openssh
            ]
            ++ lib.optional (!darwin) config.systemd.package
          )
        }${lib.optionalString darwin ":/usr/bin:/bin:/usr/sbin:/sbin"}";
      }
      // lib.optionalAttrs (config.environment.variables ? NIX_SSL_CERT_FILE) {
        inherit (config.environment.variables) NIX_SSL_CERT_FILE;
      };

      commands = [
        "plan"
        "apply"
      ]
      ++ lib.optionals (!darwin) [
        "confirm"
        "restart"
      ];

      fleetHost = pkgs.writeShellApplication {
        name = "fleet-host";
        text = ''
          case "''${1-}" in
            ${lib.concatStringsSep "|" commands}) ;;
            *)
              echo "usage: fleet-host ${lib.concatStringsSep "|" commands}" >&2
              exit 2
              ;;
          esac
          umask 077
          ${pkgs.coreutils}/bin/mkdir -p ${stateDir}
          cd ${stateDir}
          exec ${pkgs.coreutils}/bin/env -i \
            ${lib.concatStringsSep " " (lib.mapAttrsToList (k: v: lib.escapeShellArg "${k}=${v}") rootEnv)} \
            SUDO_USER="''${SUDO_USER-}" \
            ${lib.getExe pkgs.fleet} host "$1"
        '';
      };
    in
    {
      environment.systemPackages = [ fleetHost ];
    }
    # With arguments listed, sudo allows only exactly those arguments. The
    # reviewed rev and target, and the confirmation token, arrive on stdin.
    // (
      if darwin then
        {
          security.sudo.extraConfig = lib.concatMapStrings (user: ''
            ${user} ALL = (root) NOPASSWD: ${lib.concatMapStringsSep ", " (c: "${path} ${c}") commands}
          '') users;
        }
      else
        {
          security.sudo-rs.extraRules = [
            {
              inherit users;
              runAs = "root";
              commands = map (c: {
                command = "${path} ${c}";
                options = [ "NOPASSWD" ];
              }) commands;
            }
          ];
        }
    );
in
{
  flake.modules.homeManager.fleet =
    {
      config,
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
      # Off unless the machine is the workstation that updates the others.
      options.local.fleet.enable = lib.mkEnableOption "fleet and the bar's updates island";

      config = lib.mkIf config.local.fleet.enable {
        home = {
          packages = [ pkgs.fleet ];
        }
        // lib.optionalAttrs (homePersistenceRoot != null) {
          persistence.${homePersistenceRoot}.directories = [ ".local/state/fleet" ];
        };

        # Not named fleet-refresh: `fleet start refresh` runs as that transient
        # unit, which could not start while a unit of that name is loaded.
        systemd.user = {
          services.fleet-status = {
            Unit.Description = "Check which machines are behind main";
            Service = {
              Type = "oneshot";
              ExecStart = "${lib.getExe pkgs.fleet} status --refresh";
              # 75 means another fleet run holds the lock; the next tick retries.
              SuccessExitStatus = 75;
            };
          };
          timers.fleet-status = {
            Unit.Description = "Check which machines are behind main";
            Timer = {
              OnStartupSec = "2min";
              OnUnitActiveSec = "30min";
            };
            Install.WantedBy = [ "timers.target" ];
          };
        };
      };
    };

  flake.modules.nixos.fleet = helper "nixos";
  flake.modules.darwin.fleet = helper "darwin";
}
