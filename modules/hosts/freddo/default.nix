{ inputs, ... }: {
  hosts.freddo = {
    system = "x86_64-linux";
    users = [
      "admin"
      "deploy"
    ];
    deploy.buildOnTarget = true;
    update.role = "server";
  };

  flake.modules.nixos.freddo = {
    imports = with inputs.self.modules.nixos; [
      backup-server
      disko
    ];

    time.timeZone = "Europe/Oslo";

    services.restic.server.initializeRepositories = {
      audiobookshelf = [ "repo-data" ];
      bazarr = [ "repo-config" ];
      # The LLM archive: proxy capture and its derived conversation tables.
      clickhouse = [ "pvc" ];
      cliproxy = [ "pvc" ];
      hermes-agent = [ "pvc" ];
      healthlog = [ "postgres" ];
      immich = [
        "postgres"
        "uploads"
      ];
      jellyfin = [ "repo-config" ];
      # Personal Stalwart mailbox store and Bulwark webmail settings.
      mail = [
        "bulwark-settings"
        "stalwart"
      ];
      minecraft-creative = [ "world" ];
      minecraft-revelation = [ "world" ];
      minecraft-vanilla = [ "world" ];
      media-music = [
        "repo-library"
        "repo-listenbrainz-bridge-config"
        "repo-music-tagger-config"
      ];
      # The Manafish tenant's services, apart from the personal ones they share
      # a name with.
      manafishrov-leafen = [ "pvc" ];
      manafishrov-hermes = [
        "browser-pvc"
        "pvc"
      ];
      manafishrov-nextcloud = [
        "postgres"
        "pvc"
      ];
      manafishrov-pocket-id = [ "pvc" ];
      manafishrov-stalwart = [
        "bulwark-settings"
        "pvc"
      ];
      manafishrov-vaultwarden = [ "pvc" ];
      mealie = [
        "postgres"
        "pvc"
      ];
      musicgrabber = [ "repo-config" ];
      navidrome = [ "repo-data" ];
      netbird = [
        "agent-network"
        "pvc"
      ];
      opencloud = [ "pvc" ];
      pocket-id = [ "pvc" ];
      prowlarr = [ "repo-config" ];
      radarr = [ "repo-config" ];
      seerr = [ "repo-config" ];
      sonarr = [ "repo-config" ];
      # The smtp-edge queue backs up under the retired Stalwart server's group.
      stalwart = [ "smtp-edge-pvc" ];
      transmission = [ "repo-config" ];
      vaultwarden = [ "pvc" ];
    };

    services.restic.server.maintenance.keepTags = [ "legacy-minecraft" ];

    # Minecraft worlds are backed up only after player activity, so snapshot age
    # does not indicate backup health for these repositories.
    services.restic.server.maintenance.freshness.excludedRepositories = [
      "minecraft-creative/world"
      "minecraft-revelation/world"
      "minecraft-vanilla/world"
    ];

    # Media configuration is backed up weekly; all other repositories use the
    # module's 36-hour freshness threshold.
    services.restic.server.maintenance.freshness.maxAgeSeconds = {
      "bazarr/repo-config" = 8 * 24 * 60 * 60;
      "jellyfin/repo-config" = 8 * 24 * 60 * 60;
      "navidrome/repo-data" = 8 * 24 * 60 * 60;
      "prowlarr/repo-config" = 8 * 24 * 60 * 60;
      "radarr/repo-config" = 8 * 24 * 60 * 60;
      "seerr/repo-config" = 8 * 24 * 60 * 60;
      "sonarr/repo-config" = 8 * 24 * 60 * 60;
      "transmission/repo-config" = 8 * 24 * 60 * 60;
    };

    system.stateVersion = "26.05";
  };
}
