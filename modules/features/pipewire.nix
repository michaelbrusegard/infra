{
  flake.modules.nixos.pipewire = {
    services.pipewire = {
      enable = true;
      jack.enable = true;
      pulse.enable = true;
      alsa = {
        enable = true;
        support32Bit = true;
      };
      # WirePlumber puts a microphone with no saved level at 100%, which is
      # harsh on a laptop's built-in one. Its volumes are linear: 0.4³ is 40%
      # on the cubic scale volume controls show.
      wireplumber.extraConfig."50-default-source-volume" = {
        "wireplumber.settings"."device.routes.default-source-volume" = 0.064;
      };
    };
  };

  flake.modules.homeManager.pipewire =
    {
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
      # The levels and devices last picked, so they survive a reboot.
      home = lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [ ".local/state/wireplumber" ];
      };
    };
}
