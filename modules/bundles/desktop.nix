{ inputs, ... }: {
  flake.modules.nixos.desktop.home-manager.sharedModules = [
    inputs.self.modules.homeManager.desktop
    # Caches rebuilt on every boot took gigabytes of RAM on the tmpfs root.
    (
      { homePersistenceRoot, ... }:
      {
        home.persistence.${homePersistenceRoot}.directories = [ ".cache" ];
      }
    )
  ];

  # The root is a tmpfs, and agents clone whole repositories into /tmp. Keep
  # it on disk instead of in RAM and swap, emptied at boot as before.
  flake.modules.nixos.desktop.environment.persistence."/persistent".directories = [
    {
      directory = "/tmp";
      mode = "1777";
    }
  ];
  flake.modules.nixos.desktop.boot.tmp.cleanOnBoot = true;

  flake.modules.nixos.desktop.imports = with inputs.self.modules.nixos; [
    workstation
    ardia
    avahi
    binfmt
    console
    disko
    desktop-shell
    folio
    fonts
    gtk
    hyprland
    impermanence
    kanata
    lanzaboote
    localsend
    location
    netbird
    pipewire
    plymouth
    printing
    rustdesk
    tailscale
    tcp-bbr
    udisks2
    xdg-portal
    yubikey
  ];
}
