{
  flake.modules.nixos.forte = { lib, pkgs, ... }: {
    # The MT7925 stops transmitting for up to an hour on the Wi-Fi firmware from
    # October and November 2026 while it stays associated, which takes NetBird
    # down with it. The first package with a file wins, so the August build goes
    # ahead of linux-firmware.
    # TODO: drop after https://gitlab.com/kernel-firmware/linux-firmware/-/merge_requests/1448
    hardware.firmware =
      let
        blob =
          name: hash:
          pkgs.fetchurl {
            url = "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/3c11e660d3a8f8b35e12809b4b721a722b597148/mediatek/mt7925/${name}";
            inherit hash;
          };
      in
      lib.mkBefore [
        # Copied, since the firmware compressor breaks links that leave the package.
        (pkgs.runCommandLocal "mt7925-wifi-firmware-20260813" { } ''
          dir=$out/lib/firmware/mediatek/mt7925
          mkdir -p "$dir"
          cp ${blob "WIFI_RAM_CODE_MT7925_1_1.bin" "sha256-I/9TtLtjmzBIHi4GuxaIVprRupcbiXk221OYgqv70SA="} "$dir/WIFI_RAM_CODE_MT7925_1_1.bin"
          cp ${blob "WIFI_MT7925_PATCH_MCU_1_1_hdr.bin" "sha256-jrRgFNKmtBJEcu7nR22ZUAim9Asdr/74frQvMNmGmeE="} "$dir/WIFI_MT7925_PATCH_MCU_1_1_hdr.bin"
        '')
      ];

    # NetBird programs per-domain rules into systemd-resolved so asgard names
    # resolve through the tunnel while everything else stays on the local
    # network. NetworkManager has to defer to it or it rewrites resolv.conf.
    services.resolved.enable = true;

    networking = {
      wireless.iwd = {
        enable = true;
        # The iwd backend ignores NetworkManager's wifi.powersave setting.
        settings.DriverQuirks.PowerSaveDisable = "mt7925e";
      };
      networkmanager = {
        enable = true;
        dns = "systemd-resolved";
        wifi = {
          backend = "iwd";
          powersave = false;
        };
      };
      dhcpcd.enable = false;
    };

    environment.persistence."/persistent".directories = [
      "/etc/NetworkManager/system-connections"
      "/var/lib/iwd"
    ];
  };
}
