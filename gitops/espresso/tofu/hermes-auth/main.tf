locals {
  domain = "asgard.michaelbrusegard.com"
}

data "pocketid_group" "admin" {
  name = "admin"
}

resource "pocketid_client" "browser_viewer" {
  name = "Hermes Browser"

  callback_urls = [
    "https://browser.${local.domain}/oauth2/callback",
  ]

  logout_callback_urls = [
    "https://browser.${local.domain}/",
  ]

  launch_url   = "https://browser.${local.domain}/vnc.html?autoconnect=true&resize=scale&view_only=false&reconnect=true"
  pkce_enabled = true

  allowed_user_groups = [
    data.pocketid_group.admin.id,
  ]
}

moved {
  from = pocketid_client.android_viewer
  to   = pocketid_client.browser_viewer
}

resource "random_password" "oauth2_cookie_secret" {
  length           = 32
  special          = true
  override_special = "-_"
}
