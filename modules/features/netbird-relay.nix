{
  flake.modules.nixos.netbird-relay =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.local.netbirdRelay;
    in
    {
      options.local.netbirdRelay = {
        enable = lib.mkEnableOption "NetBird relay";

        # Relays do not federate: peers meet on whichever instance they were told
        # about, so this URL is the instance's identity and has to be unique
        # across every relay listed in the management server's Relay.Addresses.
        exposedAddress = lib.mkOption {
          type = lib.types.str;
          example = "rels://netbird.midgard.michaelbrusegard.com:443";
        };

        listenAddress = lib.mkOption {
          type = lib.types.str;
          default = "127.0.0.1:33080";
        };

        # Must hold NB_AUTH_SECRET matching the management server's Relay.Secret.
        environmentFile = lib.mkOption {
          type = lib.types.path;
        };

        # The relay starts QUIC only with TLS, and then serves its WebSocket
        # listener over TLS too, so a fronting proxy must speak TLS to it.
        tls = lib.mkOption {
          type = lib.types.nullOr (
            lib.types.submodule {
              options = {
                certFile = lib.mkOption { type = lib.types.str; };
                keyFile = lib.mkOption { type = lib.types.str; };
              };
            }
          );
          default = null;
        };
      };

      config = lib.mkIf cfg.enable {
        # quic-go asks for 7 MiB socket buffers and the kernel default cap is
        # smaller, so bursts of QUIC datagrams were dropped on arrival.
        boot.kernel.sysctl = lib.mkIf (cfg.tls != null) {
          "net.core.rmem_max" = 7500000;
          "net.core.wmem_max" = 7500000;
        };

        systemd.services.netbird-relay = {
          description = "NetBird relay";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];

          environment = {
            NB_LISTEN_ADDRESS = cfg.listenAddress;
            NB_EXPOSED_ADDRESS = cfg.exposedAddress;
            NB_LOG_LEVEL = "info";
            # TLS terminates in Caddy, so the peer address arrives in a header
            # that is only trustworthy coming from the local proxy.
            NB_TRUSTED_PROXIES = "127.0.0.1/32,::1/128";
          }
          // lib.optionalAttrs (cfg.tls != null) {
            NB_TLS_CERT_FILE = "%d/tls.crt";
            NB_TLS_KEY_FILE = "%d/tls.key";
          };

          serviceConfig = {
            ExecStart = lib.getExe pkgs.netbird-relay;
            EnvironmentFile = cfg.environmentFile;
            # The ACME files belong to another group; credentials hand them to
            # the dynamic user without widening that group.
            LoadCredential = lib.optionals (cfg.tls != null) [
              "tls.crt:${cfg.tls.certFile}"
              "tls.key:${cfg.tls.keyFile}"
            ];
            Restart = "always";
            RestartSec = 5;

            DynamicUser = true;
            CapabilityBoundingSet = [ "" ];
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
            ];
          };
        };
      };
    };
}
