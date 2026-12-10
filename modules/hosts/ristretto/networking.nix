{
  flake.modules.nixos.ristretto =
    { config, ... }:
    {
      # NetBird programs per-domain rules into systemd-resolved so asgard names
      # resolve through the tunnel while everything else stays on the local
      # network. NetworkManager has to defer to it or it rewrites resolv.conf.
      services.resolved.enable = true;

      networking = {
        wireless.iwd.enable = true;
        networkmanager = {
          enable = true;
          dns = "systemd-resolved";
          wifi.backend = "iwd";
          connectionConfig."ethernet.wake-on-lan" = 64;
        };
        dhcpcd.enable = false;
      };

      # Mostly reached remotely, so it joins with a setup key: a peer added that
      # way never needs an interactive login again when its session expires.
      services.netbird.clients.default = {
        config.ManagementURL = {
          Scheme = "https";
          Host = "netbird.asgard.michaelbrusegard.com:443";
        };
        login = {
          enable = true;
          inherit (config.secrets.netbird) setupKeyFile;
        };
      };

      environment.persistence."/persistent".directories = [
        "/etc/NetworkManager/system-connections"
        "/var/lib/iwd"
      ];
    };
}
