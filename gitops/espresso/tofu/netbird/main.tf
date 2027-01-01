locals {
  domain = "asgard.michaelbrusegard.com"

  resources = {
    audiobookshelf = {
      name    = "Audiobookshelf"
      address = "audiobookshelf.${local.domain}"
      group   = "media"
    }
    bazarr = {
      name    = "Bazarr"
      address = "bazarr.${local.domain}"
      group   = "media_admin"
    }
    blocky = {
      name    = "Blocky DNS"
      address = "${var.macchiato_blocky_dns_ip}/32"
      group   = "dns"
    }
    cloud = {
      name    = "OpenCloud"
      address = "cloud.${local.domain}"
      group   = "files"
    }
    cubeman = {
      name    = "Cubeman"
      address = "10.0.189.21/32"
      group   = "home"
    }
    feishin = {
      name    = "Feishin"
      address = "feishin.${local.domain}"
      group   = "media"
    }
    grafana = {
      name    = "Grafana"
      address = "grafana.${local.domain}"
      group   = "infra"
    }
    hermes_browser = {
      name    = "Hermes Browser"
      address = "browser.${local.domain}"
      group   = "infra"
    }
    cliproxy = {
      name    = "CLIProxy"
      address = "cliproxy.${local.domain}"
      group   = "infra"
    }
    healthlog = {
      name    = "HealthLog"
      address = "health.${local.domain}"
      group   = "health"
    }
    mealie = {
      name    = "Mealie"
      address = "mealie.${local.domain}"
      group   = "mealie"
    }
    homebridge = {
      name    = "Homebridge"
      address = "homebridge.${local.domain}"
      group   = "home"
    }
    hubble = {
      name    = "Hubble UI"
      address = "hubble.${local.domain}"
      group   = "infra"
    }
    jellyfin = {
      name    = "Jellyfin"
      address = "jellyfin.${local.domain}"
      group   = "media"
    }
    musicgrabber = {
      name    = "MusicGrabber"
      address = "musicgrabber.${local.domain}"
      group   = "media_admin"
    }
    navidrome = {
      name    = "Navidrome"
      address = "navidrome.${local.domain}"
      group   = "media"
    }
    netbird_admin = {
      name    = "NetBird Admin"
      address = "netbird-admin.${local.domain}"
      group   = "infra"
    }
    prowlarr = {
      name    = "Prowlarr"
      address = "prowlarr.${local.domain}"
      group   = "media_admin"
    }
    radarr = {
      name    = "Radarr"
      address = "radarr.${local.domain}"
      group   = "media_admin"
    }
    rustfs = {
      name    = "RustFS"
      address = "rustfs.${local.domain}"
      group   = "infra"
    }
    rustfs_s3 = {
      name    = "Manafish S3"
      address = "s3.manafishrov.com"
      group   = "manafish"
    }
    searxng = {
      name    = "SearXNG"
      address = "search.${local.domain}"
      group   = "infra"
    }
    seerr = {
      name    = "Seerr"
      address = "seerr.${local.domain}"
      group   = "media"
    }
    sonarr = {
      name    = "Sonarr"
      address = "sonarr.${local.domain}"
      group   = "media_admin"
    }
    stalwart = {
      name    = "Stalwart"
      address = "mail.${local.domain}"
      group   = "infra"
    }
    # Bulwark; the browser also calls mail.asgard (JMAP), so keep both in one group.
    webmail = {
      name    = "Webmail"
      address = "webmail.${local.domain}"
      group   = "infra"
    }
    transmission = {
      name    = "Transmission"
      address = "transmission.${local.domain}"
      group   = "media_admin"
    }
    vault = {
      name    = "Vaultwarden"
      address = "vault.${local.domain}"
      group   = "vault"
    }
    unifi = {
      name    = "Unifi"
      address = "unifi.${local.domain}"
      group   = "infra"
    }
    uptime = {
      name    = "Uptime Kuma"
      address = "uptime.${local.domain}"
      group   = "infra"
    }
    zigbee2mqtt = {
      name    = "zigbee2mqtt"
      address = "zigbee.${local.domain}"
      group   = "home"
    }
    pgweb = {
      name    = "Pgweb"
      address = "pgweb.${local.domain}"
      group   = "infra"
    }
    photos = {
      name    = "Immich"
      address = "photos.${local.domain}"
      group   = "public"
    }
    pocket_id = {
      name    = "Pocket ID"
      address = "id.${local.domain}"
      group   = "public"
    }
    status = {
      name    = "Status"
      address = "status.${local.domain}"
      group   = "public"
    }
  }
}

resource "netbird_group" "admins" {
  name = "Admins"
}

resource "netbird_group" "personal_devices" {
  name = "Personal Devices"
}

resource "netbird_group" "users" {
  name = "Users"
}

resource "netbird_group" "quest" {
  name = "Quest"
}

# Network routers select every peer in their group, so these stay per-site: a
# peer in the wrong one becomes an equal-metric router for a network it cannot
# reach.
resource "netbird_group" "asgard_routing_peers" {
  name = "Asgard Routing Peers"
}

moved {
  from = netbird_group.routing_peers
  to   = netbird_group.asgard_routing_peers
}

resource "netbird_group" "midgard_routing_peers" {
  name = "Midgard Routing Peers"
}

resource "netbird_group" "hermes_egress" {
  name = "Hermes Egress"
}

# Kept apart from Hermes Egress, which Quest may call into.
resource "netbird_group" "manafish_hermes_egress" {
  name = "Manafish Hermes Egress"
}

# The plural data source, because the singular one fails the whole stack while
# lungo is not registered.
data "netbird_peers" "lungo" {
  name = "lungo"
}

# No route targets this group, so its devices use their own connection.
resource "netbird_group" "cortado_egress" {
  name  = "Cortado Egress"
  peers = data.netbird_peers.lungo.ids
}

resource "netbird_group" "home" {
  name = "Home"
}

resource "netbird_group" "midgard" {
  name = "Midgard"
}

resource "netbird_group" "health" {
  name = "Health"
}

resource "netbird_group" "infra" {
  name = "Infra"
}

resource "netbird_group" "ai" {
  name = "AI"
}

resource "netbird_group" "media" {
  name = "Media"
}

resource "netbird_group" "mealie" {
  name = "Mealie"
}

resource "netbird_group" "vault" {
  name = "Vault"
}

resource "netbird_group" "files" {
  name = "Files"
}

resource "netbird_group" "media_admin" {
  name = "Media Admin"
}

resource "netbird_group" "public" {
  name = "Public"
}

resource "netbird_group" "manafish" {
  name = "Manafish"
}

resource "netbird_group" "dns" {
  name = "DNS"
}

locals {
  # Cortado can serve one route per prefix, so both Hermes agents share it.
  hermes_egress_group_ids = [
    netbird_group.hermes_egress.id,
    netbird_group.manafish_hermes_egress.id,
  ]

  resource_group_ids = {
    dns         = netbird_group.dns.id
    files       = netbird_group.files.id
    health      = netbird_group.health.id
    home        = netbird_group.home.id
    infra       = netbird_group.infra.id
    manafish    = netbird_group.manafish.id
    mealie      = netbird_group.mealie.id
    media       = netbird_group.media.id
    media_admin = netbird_group.media_admin.id
    public      = netbird_group.public.id
    vault       = netbird_group.vault.id
  }
}

resource "netbird_policy" "health_access" {
  name    = "Health Access"
  enabled = true

  rule {
    name          = "Admins to health"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.health.id]
  }
}

resource "netbird_setup_key" "macchiato" {
  name                   = "macchiato"
  type                   = "reusable"
  usage_limit            = 0
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.asgard_routing_peers.id]
  ephemeral              = false
  revoked                = false
}

resource "netbird_setup_key" "cortado" {
  name                   = "cortado"
  type                   = "reusable"
  usage_limit            = 0
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.midgard_routing_peers.id]
  ephemeral              = false
  revoked                = false
}

resource "netbird_policy" "hermes_egress_access" {
  name    = "Hermes Egress Access"
  enabled = true

  rule {
    name          = "Hermes to Cortado"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.hermes_egress.id]
    destinations  = [netbird_group.midgard_routing_peers.id]
  }
}

resource "netbird_policy" "manafish_hermes_egress_access" {
  name    = "Manafish Hermes Egress Access"
  enabled = true

  rule {
    name          = "Manafish Hermes to Cortado"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.manafish_hermes_egress.id]
    destinations  = [netbird_group.midgard_routing_peers.id]
  }
}

resource "netbird_policy" "quest_hermes_access" {
  name    = "Quest Hermes Access"
  enabled = true

  rule {
    name          = "Quest to Hermes API"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "tcp"
    ports         = ["8642"]
    sources       = [netbird_group.quest.id]
    destinations  = [netbird_group.hermes_egress.id]
  }
}

resource "netbird_route" "hermes_cortado_exit_ipv4" {
  network         = "0.0.0.0/0"
  network_id      = "hermes-cortado-exit-ipv4"
  description     = "Hermes IPv4 internet egress through Cortado"
  peer_groups     = [netbird_group.midgard_routing_peers.id]
  groups          = local.hermes_egress_group_ids
  masquerade      = true
  metric          = 50
  enabled         = true
  skip_auto_apply = false
}

# NetBird's account-level IPv6 overlay is enabled for the built-in All group.
# The provider does not yet expose ipv6_enabled_groups, so that setting remains
# in the management database while these route and group IDs stay declarative.
resource "netbird_route" "hermes_cortado_exit_ipv6" {
  network     = "::/0"
  network_id  = "hermes-cortado-exit-ipv6"
  description = "Hermes IPv6 internet egress through Cortado"
  peer_groups = [netbird_group.midgard_routing_peers.id]
  groups      = local.hermes_egress_group_ids
  masquerade  = true
  metric      = 50
  enabled     = true
}

# Opt-in exit node so admin devices can appear to be at home. It stays
# dormant until selected with `netbird networks select asgard-exit`. The client
# pairs `<id>` (0.0.0.0/0) with `<id>-v6` (::/0) into one toggle, so IPv6
# follows the IPv4 selection instead of leaking from the local network.
# Midgard has no equivalent: NetBird allows one route per prefix per peer, and
# cortado's default routes must stay auto-applied for Hermes.
resource "netbird_route" "exit" {
  for_each = {
    "asgard-exit"    = "0.0.0.0/0"
    "asgard-exit-v6" = "::/0"
  }

  network         = each.value
  network_id      = each.key
  description     = "Opt-in internet egress through Asgard"
  peer_groups     = [netbird_group.asgard_routing_peers.id]
  groups          = [netbird_group.admins.id]
  masquerade      = true
  metric          = 100
  enabled         = true
  skip_auto_apply = true
}

resource "netbird_policy" "exit_access" {
  name    = "Exit Access"
  enabled = true

  rule {
    name          = "Admins to Asgard exit"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.asgard_routing_peers.id]
  }
}

resource "netbird_network" "asgard" {
  name = "Asgard"
}

resource "netbird_network" "midgard" {
  name = "Midgard"
}

resource "netbird_network_router" "cortado" {
  network_id  = netbird_network.midgard.id
  peer_groups = [netbird_group.midgard_routing_peers.id]
  enabled     = true
  masquerade  = true
  metric      = 100
}

# Just cortado's service address, not the LAN: Blocky, Caddy, and the UIs all
# listen there, and nothing else at Midgard is exposed.
resource "netbird_network_resource" "cortado_services" {
  network_id = netbird_network.midgard.id
  name       = "Cortado Services"
  address    = "${var.cortado_services_ip}/32"
  groups     = [netbird_group.midgard.id]
  enabled    = true
}

resource "netbird_network_router" "macchiato" {
  network_id  = netbird_network.asgard.id
  peer_groups = [netbird_group.asgard_routing_peers.id]
  enabled     = true
  masquerade  = true
  metric      = 100
}

resource "netbird_network_resource" "resources" {
  for_each = local.resources

  network_id = netbird_network.asgard.id
  name       = each.value.name
  address    = each.value.address
  groups     = [local.resource_group_ids[each.value.group]]
  enabled    = true
}

resource "netbird_policy" "media_admin_access" {
  name    = "Media Admin Access"
  enabled = true

  rule {
    name          = "Admins to media admin"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.media_admin.id]
  }
}

resource "netbird_policy" "media_access" {
  name    = "Media Access"
  enabled = true

  rule {
    name          = "Users to media"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.media.id]
  }
}

resource "netbird_policy" "mealie_access" {
  name    = "Mealie Access"
  enabled = true

  rule {
    name          = "Users to Mealie"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.mealie.id]
  }
}

resource "netbird_policy" "vault_access" {
  name    = "Vault Access"
  enabled = true

  rule {
    name          = "Users to Vault"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.vault.id]
  }
}

resource "netbird_policy" "files_access" {
  name    = "Files Access"
  enabled = true

  rule {
    name          = "Users to Files"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.files.id]
  }
}

resource "netbird_account_settings" "main" {
  user_approval_required              = false
  groups_propagation_enabled          = true
  jwt_groups_enabled                  = true
  jwt_groups_claim_name               = "netbird_groups"
  jwt_allow_groups                    = ["Users", "Admins", "Personal Devices"]
  routing_peer_dns_resolution_enabled = true
  peer_login_expiration_enabled       = true
  peer_login_expiration               = 2592000
  peer_inactivity_expiration_enabled  = true
  peer_inactivity_expiration          = 2592000
}

resource "netbird_policy" "infra_access" {
  name    = "Infra Access"
  enabled = true

  rule {
    name          = "Admins to infra"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations = [
      netbird_group.infra.id,
      netbird_group.midgard_routing_peers.id,
    ]
  }
}

resource "netbird_policy" "public_access" {
  name    = "Public Access"
  enabled = true

  rule {
    name          = "Users to public"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.public.id]
  }
}

resource "netbird_policy" "manafish_access" {
  name    = "Manafish Access"
  enabled = true

  rule {
    name          = "Admins to Manafish"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.manafish.id]
  }
}

resource "netbird_policy" "home_access" {
  name    = "Home Access"
  enabled = true

  rule {
    name          = "Admins to home"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.home.id]
  }
}

resource "netbird_policy" "midgard_access" {
  name    = "Midgard Access"
  enabled = true

  rule {
    name          = "Admins to Midgard"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.admins.id]
    destinations  = [netbird_group.midgard.id]
  }
}

resource "netbird_policy" "personal_device_mesh" {
  name    = "Personal Device Mesh"
  enabled = true

  rule {
    name          = "Personal devices full mesh"
    action        = "accept"
    bidirectional = true
    enabled       = true
    protocol      = "all"
    sources       = [netbird_group.personal_devices.id]
    destinations  = [netbird_group.personal_devices.id]
  }
}

# Blocky's address lives on the routing peer itself, so queries are
# local delivery on macchiato and NetBird evaluates them against
# peer-directed ACLs — the Blocky DNS network resource only provides the
# client-side route. Both these policies and the resource are required.
resource "netbird_policy" "routing_peer_dns_udp" {
  name    = "Routing Peer DNS UDP"
  enabled = true

  rule {
    name          = "Peers to routing peer DNS (udp)"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "udp"
    ports         = ["53"]
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.asgard_routing_peers.id]
  }
}

resource "netbird_policy" "routing_peer_dns_tcp" {
  name    = "Routing Peer DNS TCP"
  enabled = true

  rule {
    name          = "Peers to routing peer DNS (tcp)"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "tcp"
    ports         = ["53"]
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.asgard_routing_peers.id]
  }
}

# The Macchiato Blocky DNS nameserver group targets the Blocky DNS network
# resource (macchiato's stable server LAN address routed via the routing peer);
# NetBird ACLs are default-deny, so DNS needs its own policies.
resource "netbird_policy" "dns_access_udp" {
  name    = "DNS Access UDP"
  enabled = true

  rule {
    name          = "Peers to Blocky DNS (udp)"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "udp"
    ports         = ["53"]
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.dns.id]
  }
}

resource "netbird_policy" "dns_access_tcp" {
  name    = "DNS Access TCP"
  enabled = true

  rule {
    name          = "Peers to Blocky DNS (tcp)"
    action        = "accept"
    bidirectional = false
    enabled       = true
    protocol      = "tcp"
    ports         = ["53"]
    sources       = [netbird_group.users.id]
    destinations  = [netbird_group.dns.id]
  }
}

# NetBird serves the private AI endpoint locally. Every other DNS query from
# Hermes must retain Kubernetes service discovery and the cluster's upstreams.
resource "netbird_nameserver_group" "hermes_cluster_dns" {
  name    = "Hermes Cluster DNS"
  enabled = true
  primary = true
  groups  = local.hermes_egress_group_ids

  nameservers = [
    {
      ip      = "10.43.0.10"
      ns_type = "udp"
      port    = 53
    }
  ]

  search_domains_enabled = false
}

# Resolve the router, NetBird control plane and STUN/TURN publicly so the
# tunnel can bootstrap without depending on itself, and to avoid hairpin loops.
resource "netbird_nameserver_group" "router_public_dns" {
  name    = "Bootstrap Public DNS"
  enabled = true
  primary = false
  domains = [
    "router.${local.domain}",
    "netbird.${local.domain}",
    "turn.${local.domain}",
  ]
  groups = [netbird_group.users.id]

  nameservers = [
    {
      ip      = "1.1.1.1"
      ns_type = "udp"
      port    = 53
    }
  ]

  search_domains_enabled = false
}

resource "netbird_nameserver_group" "macchiato_blocky_dns" {
  name    = "Macchiato Blocky DNS"
  enabled = true
  primary = false
  domains = [local.domain]
  groups  = [netbird_group.users.id]

  nameservers = [
    {
      ip      = var.macchiato_blocky_dns_ip
      ns_type = "udp"
      port    = 53
    }
  ]

  search_domains_enabled = true
}

# Scoped to admins: they are the only peers with a route into Midgard, so
# handing this resolver to anyone else would stall their midgard lookups.
resource "netbird_nameserver_group" "cortado_blocky_dns" {
  name    = "Cortado Blocky DNS"
  enabled = true
  primary = false
  domains = ["midgard.michaelbrusegard.com"]
  groups  = [netbird_group.admins.id]

  nameservers = [
    {
      ip      = var.cortado_services_ip
      ns_type = "udp"
      port    = 53
    }
  ]

  search_domains_enabled = false
}

# Resolve where the traffic leaves, or CDNs hand out servers near the network
# the device is on and the queries themselves skip the exit.
resource "netbird_nameserver_group" "cortado_egress_dns" {
  name    = "Cortado Egress DNS"
  enabled = false
  primary = true
  groups  = [netbird_group.cortado_egress.id]

  nameservers = [
    {
      ip      = var.cortado_services_ip
      ns_type = "udp"
      port    = 53
    }
  ]

  search_domains_enabled = false
}

# The provider authenticates as this user, so NetBird rejects destroying it
# ("self deletion is not allowed"). Forget it from state without deleting.
removed {
  from = netbird_user.michael

  lifecycle {
    destroy = false
  }
}

moved {
  from = netbird_network_resource.resources["cliproxyapi"]
  to   = netbird_network_resource.resources["cliproxy"]
}
