{
  flake.modules.nixos.cortado =
    {
      config,
      lib,
      ...
    }:
    let
      # Physical labels verified on the Qotom chassis:
      #   ports 1-2: 10 GbE (Aquantia AQC113C)
      #   ports 3-6: 2.5 GbE (Intel I226-V)
      wanInterface = "enp7s0"; # port 6
      lanInterfaces = [
        "enp1s0" # port 1
        "enp2s0" # port 2
        "enp4s0" # port 3, planned UniFi AP trunk
        "enp5s0" # port 4
        "enp6s0" # port 5
      ];
      lanBridge = "br_lan";
      iotInterface = "iot";
      netbirdInterface = "vpn_clients";
      baseDomain = "midgard.michaelbrusegard.com";
      routerDomain = "router.${baseDomain}";
      netbirdDomain = "netbird.${baseDomain}";
      relayPort = 33080;

      # The relay needs the WAN open on 443, which is also Caddy's port, so every
      # other vhost has to say no to the internet itself.
      internalOnly = ''
        @external not remote_ip 10.0.15.0/24 10.0.17.0/24 100.64.0.0/10 fd7a:115c:a1e0::/48 fdaf:859e:7392::/48
        respond @external 403
      '';
    in
    {
      boot.kernel.sysctl = {
        "net.ipv6.conf.all.forwarding" = 1;
        # Forwarding normally disables WAN router advertisements. Value 2 keeps
        # them enabled so dhcpcd can obtain a native address and delegated prefix.
        "net.ipv6.conf.${wanInterface}.accept_ra" = 2;
      };

      networking = {
        useDHCP = false;
        nftables.enable = true;
        bridges.${lanBridge}.interfaces = lanInterfaces;

        nameservers = [
          "127.0.0.1"
          "::1"
          "1.1.1.1"
          "2606:4700:4700::1111"
        ];

        vlans.${iotInterface} = {
          id = 17;
          interface = lanBridge;
        };

        interfaces = {
          "${wanInterface}" = {
            useDHCP = true;
            # Privacy addresses rotate daily, and cloudflare-dyndns publishes
            # whatever address ipify sees, so the backup MX's AAAA kept changing.
            # A router's WAN address should be stable.
            tempAddress = "disabled";
          };
          "${lanBridge}" = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.15.1";
                prefixLength = 24;
              }
            ];
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:15::1";
                prefixLength = 64;
              }
            ];
          };
          "${iotInterface}" = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.17.1";
                prefixLength = 24;
              }
            ];
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:17::1";
                prefixLength = 64;
              }
            ];
          };
        };

        # Request an IPv4 address (ia_na) and an IPv6 prefix delegation (ia_pd),
        # splitting the delegated /64s across the trusted and IoT networks.
        dhcpcd = {
          enable = true;
          denyInterfaces = [
            lanBridge
            iotInterface
          ];
          extraConfig = ''
            interface ${wanInterface}
              ia_na 1
              ia_pd 1 ${lanBridge}/0/64 ${iotInterface}/1/64
          '';
        };

        # Peers dial the relay's QUIC at netbird.midgard:443, but TCP 443 is
        # Caddy's, so the relay listens elsewhere and only WAN UDP is redirected.
        nftables.tables.netbird-relay-quic = {
          family = "inet";
          content = ''
            chain prerouting {
              type nat hook prerouting priority dstnat; policy accept;
              iifname "${wanInterface}" udp dport 443 redirect to :${toString relayPort}
            }
          '';
        };

        # IPv4 only. Native IPv6 is routed without NAT66.
        nat = {
          enable = true;
          externalInterface = wanInterface;
          internalInterfaces = [
            lanBridge
            iotInterface
            netbirdInterface
          ];
        };

        firewall = {
          enable = true;
          # NetBird peers are gated by the account's access policies, so the host
          # firewall does not filter them again.
          trustedInterfaces = [
            lanBridge
            netbirdInterface
          ];
          filterForward = true;

          # Only QUIC that the relay redirect below rewrote, never the port itself.
          extraInputRules = ''
            iifname "${wanInterface}" udp dport ${toString relayPort} ct status dnat accept
          '';

          extraForwardRules = ''
            # Never permit unsolicited forwarding from the ISP.
            iifname "${wanInterface}" drop

            # The ISP silently drops private destinations. Refuse them here so
            # the sender gives up at once: NetBird peers advertise the private
            # address they reach their relay at, and a client dialing it
            # waits 30 seconds on silence before falling back to the name.
            oifname "${wanInterface}" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } meta l4proto tcp reject with tcp reset
            oifname "${wanInterface}" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } reject with icmpx admin-prohibited
            oifname "${wanInterface}" ip6 daddr fc00::/7 meta l4proto tcp reject with tcp reset
            oifname "${wanInterface}" ip6 daddr fc00::/7 reject with icmpx admin-prohibited

            iifname "${lanBridge}" oifname "${wanInterface}" accept
            iifname "${lanBridge}" oifname "${iotInterface}" accept
            iifname "${netbirdInterface}" oifname { "${lanBridge}", "${iotInterface}", "${wanInterface}" } accept

            # IoT network: internet only, resolving through this router. Outside
            # DNS is dropped so a device cannot bypass blocky with its own resolver.
            iifname "${iotInterface}" oifname "${wanInterface}" meta l4proto { tcp, udp } th dport { 53, 853 } drop
            iifname "${iotInterface}" oifname "${wanInterface}" accept
            # Reaching the trusted network is blocked by the default-drop policy.
          '';

          interfaces = {
            "${iotInterface}" = {
              allowedTCPPorts = [ 53 ];
              allowedUDPPorts = [
                53
                67
              ];
            };
            # The NetBird relay has to be reachable from the internet to be of any
            # use. Caddy shares the port, so its other vhosts refuse non-local
            # clients themselves.
            # SSH from the internet is the way in when NetBird is unreachable.
            "${wanInterface}" = {
              allowedTCPPorts = [ 443 ] ++ config.services.openssh.ports;
            };
          };
        };
      };

      # Opened on the WAN interface above instead of on every interface, which
      # would include IoT.
      services.openssh.openFirewall = lib.mkForce false;

      security.acme = {
        acceptTerms = true;
        defaults.email = config.secrets.acme.email;
        certs.${baseDomain} = {
          domain = "*.${baseDomain}";
          extraDomainNames = [ baseDomain ];
          dnsProvider = "cloudflare";
          # lego asks Cloudflare's nameservers for the record over IPv6, which
          # Monkeybrains drops, so the check times out and renewal fails.
          # Remove this once their IPv6 works.
          extraLegoFlags = [
            "--dns.propagation-wait"
            "30s"
          ];
          credentialFiles."CLOUDFLARE_DNS_API_TOKEN_FILE" = config.secrets.cloudflare-dyndns.apiTokenFile;
          group = "caddy";
          # Postfix serves this certificate for the secondary MX.
          reloadServices = [
            "caddy"
            "netbird-relay"
            "postfix"
          ];
        };
      };

      # The ACME account and issued certificates must survive reboots, or every
      # boot burns Let's Encrypt rate limit.
      environment.persistence."/persistent".directories = [
        {
          directory = "/var/lib/acme";
          user = "acme";
          group = "acme";
          mode = "0755";
        }
        # Mail queued by the secondary MX must survive reboots.
        "/var/lib/postfix"
      ];

      services = {
        cloudflare-dyndns = {
          domains = [ routerDomain ];
          # Monkeybrains' IPv6 carries no traffic, so looking up the address
          # fails the unit, and a switch that lands on a failure rolls back.
          # Remove this once their IPv6 works.
          ipv6 = lib.mkForce false;
        };

        # Only the ULAs are advertised: Monkeybrains' IPv6 has carried no
        # traffic since at least 2026-12-12, and clients holding a public
        # address from the delegated prefix tried it first and stalled, or
        # failed outright where nothing falls back to IPv4, like NetBird's QUIC
        # relay dialer. Advertise ::/64 again once their IPv6 works.
        # The ISP renumbers the delegated prefix without notice; radvd's default
        # lifetimes kept clients on the dead prefix for up to four hours. Short
        # lifetimes let them move to the new one within half an hour.
        radvd = {
          enable = true;
          config = ''
            interface ${lanBridge} {
              AdvSendAdvert on;
              prefix fd7a:115c:a1e0:15::/64 {
                AdvOnLink on;
                AdvAutonomous on;
                AdvPreferredLifetime 1800;
                AdvValidLifetime 3600;
              };
            };

            interface ${iotInterface} {
              AdvSendAdvert on;
              prefix fd7a:115c:a1e0:17::/64 {
                AdvOnLink on;
                AdvAutonomous on;
                AdvPreferredLifetime 1800;
                AdvValidLifetime 3600;
              };
            };
          '';
        };

        # Blocky owns DNS; dnsmasq only provides DHCP leases and options.
        dnsmasq = {
          enable = true;
          settings = {
            port = 0;
            bind-interfaces = true;
            interface = [
              lanBridge
              iotInterface
            ];
            dhcp-authoritative = true;
            dhcp-range = [
              "set:trusted,10.0.15.2,10.0.15.254,24h"
              "set:iot,10.0.17.2,10.0.17.254,24h"
            ];
            dhcp-host = [
              "74:fa:29:26:eb:42,10.0.15.2,unifi-ap"
              "30:23:03:06:6c:3c,10.0.15.10,forte"
              "00:ae:f7:6e:83:75,10.0.17.54,valetudo"
            ];
            dhcp-option = [
              "tag:trusted,option:router,10.0.15.1"
              "tag:trusted,option:dns-server,10.0.15.1"
              "tag:iot,option:router,10.0.17.1"
              "tag:iot,option:dns-server,10.0.17.1"
            ];
          };
        };

        blocky.settings = {
          # Override the public dyndns record on the LAN so local clients reach
          # Cortado directly instead of hairpinning off the WAN address.
          customDNS.mapping = {
            "${routerDomain}" = "10.0.15.1,fd7a:115c:a1e0:15::1";
            "home-assistant.${baseDomain}" = "10.0.15.1,fd7a:115c:a1e0:15::1";
            "unifi.${baseDomain}" = "10.0.15.1,fd7a:115c:a1e0:15::1";
            "valetudo.${baseDomain}" = "10.0.15.1,fd7a:115c:a1e0:15::1";
          };
        };

        # TLS for the names Blocky maps above. Reachable from the trusted LAN and
        # NetBird only; the WAN firewall stays closed, which is also why the cert
        # comes from a DNS-01 challenge rather than HTTP-01.
        caddy = {
          enable = true;
          virtualHosts = {
            "unifi.${baseDomain}" = {
              useACMEHost = baseDomain;
              extraConfig = ''
                ${internalOnly}
                reverse_proxy https://127.0.0.1:8443 {
                  transport http {
                    tls_insecure_skip_verify
                  }
                  # The controller rejects POSTs whose Origin port differs from its
                  # own 8443, which is every browser request through this proxy.
                  # Only the trusted LAN and NetBird reach Caddy, so losing the
                  # origin check costs little.
                  header_up -Origin
                  header_up -Referer
                }
              '';
            };
            "home-assistant.${baseDomain}" = {
              useACMEHost = baseDomain;
              extraConfig = ''
                ${internalOnly}
                reverse_proxy 127.0.0.1:8123
              '';
            };
            # Mirrors the paths the espresso relay is served on, so both relays
            # look identical to clients apart from the hostname.
            ${netbirdDomain} = {
              useACMEHost = baseDomain;
              extraConfig = ''
                reverse_proxy /relay* https://127.0.0.1:${toString relayPort} {
                  transport http {
                    tls_server_name ${netbirdDomain}
                  }
                }
                reverse_proxy /ws-proxy* https://127.0.0.1:${toString relayPort} {
                  transport http {
                    tls_server_name ${netbirdDomain}
                  }
                }
              '';
            };
            "valetudo.${baseDomain}" = {
              useACMEHost = baseDomain;
              extraConfig = ''
                ${internalOnly}
                reverse_proxy 10.0.17.54:80
              '';
            };
          };
        };

        netbird = {
          useRoutingFeatures = "server";
          clients.default = {
            interface = netbirdInterface;
            port = 51820;
            config = {
              DNSLabels = [ config.networking.hostName ];
              ManagementURL = {
                Scheme = "https";
                Host = "netbird.asgard.michaelbrusegard.com:443";
              };
            };
            login = {
              enable = true;
              inherit (config.secrets.netbird) setupKeyFile;
            };
          };
        };
      };

      # Second relay for the mesh. Peers pick the lowest-latency one, so anything
      # in San Francisco stops hairpinning its traffic through Norway.
      local.netbirdRelay = {
        enable = true;
        exposedAddress = "rels://${netbirdDomain}:443";
        # All addresses, so QUIC redirected from the WAN reaches it. The
        # firewall still keeps TCP on this port off the WAN.
        listenAddress = ":${toString relayPort}";
        inherit (config.secrets.netbird) environmentFile;
        tls = {
          certFile = "/var/lib/acme/${baseDomain}/fullchain.pem";
          keyFile = "/var/lib/acme/${baseDomain}/key.pem";
        };
      };
    };
}
