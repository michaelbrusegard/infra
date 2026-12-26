{ inputs, ... }: {
  flake.modules.nixos.netbird =
    {
      config,
      lib,
      users,
      ...
    }:
    {
      # The client package comes from unstable, and 26.05's module rewrites the
      # desktop file NetBird shipped before its Wails UI. Use the matching module.
      disabledModules = [ "services/networking/netbird.nix" ];
      imports = [ "${inputs.nixpkgs-unstable}/nixos/modules/services/networking/netbird.nix" ];

      # Split DNS needs systemd-resolved, which hosts enable themselves: a router
      # running its own resolver on port 53 wants nothing to do with it.
      services.netbird = {
        useRoutingFeatures = lib.mkDefault "client";
        clients.default = {
          # Install the wrappers as plain `netbird` and `netbird-ui` instead of
          # suffixing them with the client name.
          bin.suffix = "";
          port = lib.mkDefault 51820;
          # Post-quantum key exchange in permissive mode: peers without it, such
          # as the phones and the embedded proxy, still connect on classic
          # WireGuard.
          environment.NB_ENABLE_PQ_MLKEM = "true";
          config = {
            WgIface = lib.mkForce config.services.netbird.clients.default.interface;
            WgPort = lib.mkForce config.services.netbird.clients.default.port;
          };
        };
      };

      users.users = lib.optionalAttrs (builtins.elem "michaelbrusegard" users) {
        michaelbrusegard.extraGroups = [
          config.services.netbird.clients.default.user.group
        ];
      };

      environment.persistence."/persistent".directories = [
        config.services.netbird.clients.default.dir.state
      ];
    };
}
