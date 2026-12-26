{
  inputs,
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;

  isDarwin = host: lib.hasSuffix "-darwin" host.system;
  isRaspberryPi = host: host.platform == "raspberrypi";

  specialArgs = name: host: {
    inherit name;
    inherit (host) users;
    inherit (inputs) nixos-raspberrypi;
    isWsl = host.platform == "wsl";
  };

  modulesFor =
    class: host:
    [
      config.flake.modules.${class}.${host.configuration}
      inputs.secrets."${class}Modules".${host.secrets}
    ]
    ++ map (user: config.flake.modules.${class}.${user}) host.users;

  mkNixos =
    name: host:
    (
      if isRaspberryPi host then
        args: inputs.nixos-raspberrypi.lib.nixosSystem (args // { inherit (inputs) nixpkgs; })
      else
        inputs.nixpkgs.lib.nixosSystem
    )
      {
        inherit (host) system;
        specialArgs = specialArgs name host;
        modules = modulesFor "nixos" host;
      };

  mkDarwin =
    name: host:
    inputs.nix-darwin.lib.darwinSystem {
      inherit (host) system;
      specialArgs = specialArgs name host;
      modules = modulesFor "darwin" host ++ [ inputs.brew-nix.darwinModules.default ];
    };

  nixosHosts = lib.filterAttrs (_: host: !isDarwin host) config.hosts;
  darwinHosts = lib.filterAttrs (_: isDarwin) config.hosts;

  attribute =
    name: host:
    if isDarwin host then
      "darwinConfigurations.${name}.system"
    else
      "nixosConfigurations.${name}.config.system.build.toplevel";

  ciHost = name: host: {
    inherit name;
    inherit (host) system;
    deployed = host.deploy != null;
    attribute = attribute name host;
  };

  fleetHost = name: host: {
    inherit (host.update) role;
    inherit (host) system;
    platform = if isDarwin host then "darwin" else "nixos";
    ssh =
      if host.update.ssh != null then
        host.update.ssh
      else if host.deploy != null then
        "deploy-${name}"
      else
        null;
    inherit (host.update) check;
    buildOnTarget = host.deploy != null && host.deploy.buildOnTarget;
    cluster = if host.update.role == "cluster" then host.configuration else null;
    attribute = attribute name host;
  };
in
{
  options.hosts = mkOption {
    default = { };
    type = types.attrsOf (
      types.submodule (
        {
          name,
          config,
          ...
        }:
        {
          options = {
            system = mkOption { type = types.str; };
            users = mkOption { type = types.listOf types.str; };
            configuration = mkOption {
              type = types.str;
              default = name;
            };
            secrets = mkOption {
              type = types.str;
              default = config.configuration;
            };
            platform = mkOption {
              type = types.nullOr (
                types.enum [
                  "wsl"
                  "raspberrypi"
                ]
              );
              default = null;
            };
            # A server fleet reaches as the deploy user through its
            # deploy-<name> ssh alias, and CI builds in full. With
            # buildOnTarget it builds its own system instead of the machine
            # running fleet.
            deploy = mkOption {
              type = types.nullOr (
                types.submodule {
                  options.buildOnTarget = mkOption {
                    type = types.bool;
                    default = false;
                  };
                }
              );
              default = null;
            };
            update = mkOption {
              type = types.nullOr (
                types.submodule {
                  options = {
                    role = mkOption {
                      type = types.enum [
                        "workstation"
                        "server"
                        "router"
                        "cluster"
                      ];
                    };
                    ssh = mkOption {
                      type = types.nullOr types.str;
                      default = null;
                    };
                    # For a machine whose ssh alias wakes it: the bar's
                    # regular checks connect through this one instead, so
                    # they never wake it, and waking it stays a click.
                    check = mkOption {
                      type = types.nullOr types.str;
                      default = null;
                    };
                  };
                }
              );
              default = null;
            };
          };
        }
      )
    );
  };

  config.flake = {
    ci.hosts = lib.mapAttrsToList (_: names: ciHost (lib.head names) config.hosts.${lib.head names}) (
      lib.groupBy (name: config.hosts.${name}.configuration) (lib.attrNames config.hosts)
    );
    fleet.hosts = lib.mapAttrs fleetHost (lib.filterAttrs (_: host: host.update != null) config.hosts);
    nixosConfigurations = lib.mapAttrs mkNixos nixosHosts;
    darwinConfigurations = lib.mapAttrs mkDarwin darwinHosts;
  };
}
