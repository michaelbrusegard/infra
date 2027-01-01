{
  flake.modules.nixos.macchiato =
    {
      config,
      lib,
      ...
    }:
    let
      wanInterface = "enp2s0";
      clientInterfaces = [
        "enp3s0"
        "enp4s0"
      ];
      serverInterfaces = [
        "enp5s0"
        "enp1s0f0"
        "enp1s0f1"
      ];

      publicGateway = {
        ipv4 = "10.0.188.2";
        ipv6 = "fd7a:115c:a1e0:188::2";
      };
      stalwartEdge = {
        ipv4 = "10.0.188.12";
        ipv6 = "fd7a:115c:a1e0:188::12";
      };
      leafenCalls = {
        ipv4 = "10.0.188.15";
        ipv6 = "fd7a:115c:a1e0:188::15";
      };
      netbirdRelay = {
        ipv4 = "10.0.188.33";
        ipv6 = "fd7a:115c:a1e0:188::33";
      };
      netbirdCoturn = {
        ipv4 = "10.0.188.34";
        ipv6 = "fd7a:115c:a1e0:188::34";
      };
      minecraftRouter = {
        ipv4 = "10.0.188.50";
        ipv6 = "fd7a:115c:a1e0:188::50";
      };
      nextcloudEturnal = {
        ipv4 = "10.0.187.3";
        ipv6 = "fd7a:115c:a1e0:187::3";
      };
      forward =
        destination: proto: port:
        destination // { inherit proto port; };

      # Public WAN forwards are declared once and rendered for both address
      # families. Keep port ranges separate because nftables cannot represent a
      # range-to-range translation in the anonymous map used for single ports.
      publicPortForwards = [
        (forward publicGateway "tcp" 80)
        (forward publicGateway "tcp" 443)
        # Shared server-to-server SMTP edge. Clients use JMAP through HTTPS.
        (forward stalwartEdge "tcp" 25)
        # Backup MX handoff requires the pinned cortado client certificate.
        (forward stalwartEdge "tcp" 2525)
        # QUIC to the NetBird relay; TCP 443 stays with the gateway.
        (forward netbirdRelay "udp" 443)
        (forward netbirdCoturn "udp" 3478)
        # Sound and video of calls in the Manafish Leafen.
        (forward leafenCalls "udp" 7882)
        # mc-router fans out by handshake hostname (*.eldians.com).
        (forward minecraftRouter "tcp" 25565)
        (forward nextcloudEturnal "udp" 5349)
        (forward nextcloudEturnal "tcp" 5349)
      ];
      turnRelayFirstPort = 49152;
      turnRelayForward = nextcloudEturnal // {
        proto = "udp";
        ports = "${toString turnRelayFirstPort}-65535";
      };
      mkIPv4Forward = forward: {
        destination = "${forward.ipv4}:${toString forward.port}";
        inherit (forward) proto;
        sourcePort = forward.port;
      };
      forwardMap =
        family:
        lib.concatMapStringsSep ", " (
          forward:
          "${forward.proto} . ${toString forward.port} : ${forward.${family}} . ${toString forward.port}"
        ) publicPortForwards;
    in
    {
      assertions =
        let
          netbirdPort = config.services.netbird.clients.default.port;
        in
        [
          {
            assertion = netbirdPort < turnRelayFirstPort;
            message = "macchiato's NetBird port ${toString netbirdPort} is inside the TURN relay range forwarded to eturnal, so peers' first packets to it would go to eturnal. Pick a port below ${toString turnRelayFirstPort}.";
          }
        ];

      boot.kernel.sysctl = {
        "net.ipv6.conf.all.forwarding" = 1;
        # Accept router advertisements on WAN even with forwarding enabled
        # (normally forwarding disables RA acceptance; value 2 overrides that)
        "net.ipv6.conf.${wanInterface}.accept_ra" = 2;
        # Every k3s node announces the service VIPs, so the router spreads
        # connections across them. The default IPv6 hash includes the flow
        # label, which a client's TCP stack changes after a retransmit
        # timeout; the connection then lands on another node and is reset.
        # Hash on addresses and ports so a connection stays on one node.
        "net.ipv6.fib_multipath_hash_policy" = 1;
      };

      # igc reserves two Tx descriptors too few for a TSO packet, and when the
      # ring fills it can stop without telling the NIC about queued packets.
      # The ring to espresso-0 fills whenever 10G traffic heads to its 2.5G
      # port, so the queue hangs every few days and the reset drops the link.
      # With TSO off, the kernel splits packets before igc sees them.
      # TODO: drop once nixpkgs' kernel has https://lists.osuosl.org/pipermail/intel-wired-lan/Week-of-Mon-20260928/057362.html
      systemd.network.links."10-igc" = {
        matchConfig.Driver = "igc";
        # Only the first matching .link file applies, so this repeats the
        # naming from systemd's 99-default.link.
        linkConfig = {
          NamePolicy = "keep kernel database onboard slot path";
          AlternativeNamesPolicy = "database onboard slot path mac";
          MACAddressPolicy = "persistent";
          TCPSegmentationOffload = false;
          TCP6SegmentationOffload = false;
        };
      };

      networking = {
        useDHCP = false;
        nftables.enable = true;
        bridges.br_clients.interfaces = clientInterfaces;
        bridges.br_servers.interfaces = serverInterfaces;

        nameservers = [
          "127.0.0.1"
          "::1"
          "1.1.1.1"
          "2606:4700:4700::1111"
        ];

        vlans = {
          iot = {
            id = 189;
            interface = "br_clients";
          };
          guest = {
            id = 190;
            interface = "br_clients";
          };
        };

        interfaces = {
          "${wanInterface}".useDHCP = true;

          # Client VLAN: personal devices, APs, TVs (10.0.186.0/24)
          br_clients = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.186.1";
                prefixLength = 24;
              }
            ];
            # Stable ULA gateway for internal IPv6 (not affected by ISP prefix changes)
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:186::1";
                prefixLength = 64;
              }
            ];
          };

          # Guest VLAN: isolated internet-only access for visitors (10.0.190.0/24)
          guest = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.190.1";
                prefixLength = 24;
              }
            ];
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:190::1";
                prefixLength = 64;
              }
            ];
          };

          # IoT VLAN: isolated smart-home devices with internet access (10.0.189.0/24)
          iot = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.189.1";
                prefixLength = 24;
              }
            ];
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:189::1";
                prefixLength = 64;
              }
            ];
          };

          # Server VLAN: k3s cluster nodes and other servers (10.0.187.0/24)
          br_servers = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = "10.0.187.1";
                prefixLength = 24;
              }
            ];
            ipv6.addresses = [
              {
                address = "fd7a:115c:a1e0:187::1";
                prefixLength = 64;
              }
            ];
          };
        };

        # WAN DHCP client: requests an IPv4 address (ia_na) and an IPv6 prefix
        # delegation (ia_pd) from the ISP, splitting the delegated /64s across bridges
        dhcpcd = {
          enable = true;
          denyInterfaces = [
            "br_clients"
            "br_servers"
            "iot"
            "guest"
          ];
          extraConfig = ''
            interface ${wanInterface}
              ia_na 1
              ia_pd 1 br_clients/0/64 br_servers/1/64 iot/2/64 guest/3/64
          '';
        };

        # IPv4 NAT (masquerade) for outbound internet access from both VLANs.
        # Outbound IPv6 stays native — devices use public GUA addresses from prefix
        # delegation. Inbound IPv6 DNAT is defined separately below because the
        # cluster service VIPs use stable ULAs.
        nat = {
          enable = true;
          externalInterface = wanInterface;
          internalInterfaces = [
            "br_clients"
            "br_servers"
            "iot"
            "guest"
            "vpn_clients"
          ];
          forwardPorts = map mkIPv4Forward publicPortForwards;
        };

        # networking.nat renders ranges as anonymous range-to-range maps, which
        # nftables does not support. Address-only DNAT preserves the relay port.
        nftables.tables."ipv4-relay-port-forward" = {
          family = "ip";
          content = ''
            chain prerouting {
              type nat hook prerouting priority dstnat; policy accept;

              iifname "${wanInterface}" ${turnRelayForward.proto} dport ${turnRelayForward.ports} dnat to ${turnRelayForward.ipv4}
            }
          '';
        };

        # Mirror the IPv4 WAN forwards above for IPv6. The public DNS records point
        # at macchiato's dynamic WAN GUA, while the routed cluster service VIPs use
        # stable ULAs, so inbound connections need destination NAT. Keeping this in
        # a dedicated table avoids enabling outbound NAT66 for the LAN bridges.
        nftables.tables."ipv6-port-forward" = {
          family = "ip6";
          content = ''
            chain prerouting {
              type nat hook prerouting priority dstnat; policy accept;

              iifname "${wanInterface}" meta l4proto { tcp, udp } dnat meta l4proto . th dport map { ${forwardMap "ipv6"} }

              # Address-only DNAT preserves the original relay port. nftables does
              # not support mapping one anonymous port range to another.
              iifname "${wanInterface}" ${turnRelayForward.proto} dport ${turnRelayForward.ports} dnat to ${turnRelayForward.ipv6}
            }
          '';
        };

        # Clients that resolve a published name publicly reach the WAN addresses
        # from inside. NetBird's bootstrap DNS does this for its control plane,
        # and without a hairpin its Signal stream never reconnects. Replies from
        # the cluster come back through the router, so IPv6 needs no source NAT;
        # IPv4 is masqueraded by networking.nat's port forward loopback rule.
        # The internal router addresses are excluded so the services listening
        # on them keep their ports.
        nftables.tables."wan-hairpin" = {
          family = "inet";
          content = ''
            chain prerouting {
              type nat hook prerouting priority dstnat; policy accept;

              iifname "br_clients" fib daddr type local ip daddr != { 10.0.0.0/8, 100.64.0.0/10 } meta l4proto { tcp, udp } dnat ip to meta l4proto . th dport map { ${forwardMap "ipv4"} }
              iifname "br_clients" fib daddr type local ip6 daddr != { fc00::/7, fe80::/10 } meta l4proto { tcp, udp } dnat ip6 to meta l4proto . th dport map { ${forwardMap "ipv6"} }
            }
          '';
        };

        firewall = {
          enable = true;
          trustedInterfaces = [
            "br_clients"
            "br_servers"
            "vpn_clients"
          ];
          # Create a forward chain with default-drop policy so extraForwardRules
          # are actually enforced. Established/related and NAT-forwarded traffic
          # are handled automatically by the NixOS firewall module.
          filterForward = true;

          extraForwardRules = ''
            # Block unsolicited new connections from the internet. LAN devices get
            # public IPv6 addresses via prefix delegation, so this is essential.
            iifname "${wanInterface}" drop

            # Internal service VIP subnet: published cluster services live on 188,
            # so clients and servers are both allowed to reach those routed VIPs.
            iifname { "br_clients", "br_servers" } ip daddr 10.0.188.0/24 accept
            iifname { "br_clients", "br_servers" } ip6 daddr fd7a:115c:a1e0:188::/64 accept

            # NetBird peers may reach the internal client, server, and cluster VIP
            # subnets through macchiato.
            iifname "vpn_clients" ip daddr { 10.0.186.0/24, 10.0.187.0/24, 10.0.188.0/24, 10.0.189.0/24 } accept
            iifname "vpn_clients" ip6 daddr { fd7a:115c:a1e0:186::/64, fd7a:115c:a1e0:187::/64, fd7a:115c:a1e0:188::/64, fd7a:115c:a1e0:189::/64 } accept

            # NetBird exit-node: VPN clients that activate the 0.0.0.0/0 route
            # have their internet traffic forwarded out via WAN (NAT masquerade).
            iifname "vpn_clients" oifname "${wanInterface}" accept

            # Stated here so client internet access does not hinge on the accept
            # rule the NAT module adds for its internal interfaces.
            iifname "br_clients" oifname "${wanInterface}" accept

            # Allow servers to initiate connections to client devices when needed.
            iifname "br_servers" oifname "br_clients" accept

            # Allow servers, including k3s nodes and pods, to reach the internet.
            iifname "br_servers" oifname "${wanInterface}" accept

            # Allow client devices to reach servers (e.g. SSH to cluster nodes).
            iifname "br_clients" oifname "br_servers" accept

            # Allow client devices to reach IoT devices.
            iifname "br_clients" oifname "iot" accept

            # IoT network: internet only, resolving through this router. Outside
            # DNS is dropped so a device cannot bypass blocky with its own resolver.
            iifname "iot" oifname "${wanInterface}" meta l4proto { tcp, udp } th dport { 53, 853 } drop
            iifname "iot" oifname "${wanInterface}" accept
            # Internal subnets are blocked by the default-drop policy.

            # Guest network: internet only, no access to internal subnets.
            # Internal traffic is blocked by the default-drop policy.
            iifname "guest" oifname "${wanInterface}" accept
          '';

          # SSH stays reachable from the WAN. The trusted interfaces reach it
          # anyway, and guest and IoT get DHCP and DNS only.
          interfaces = {
            ${wanInterface}.allowedTCPPorts = config.services.openssh.ports;
            # IoT devices need DHCP and DNS from the router, nothing else
            "iot" = {
              allowedTCPPorts = [ 53 ];
              allowedUDPPorts = [
                53
                67
              ];
            };
            # Guest devices need DHCP and DNS from the router, nothing else
            "guest" = {
              allowedTCPPorts = [ 53 ];
              allowedUDPPorts = [
                53
                67
              ];
            };
          };
        };
      };

    };
}
