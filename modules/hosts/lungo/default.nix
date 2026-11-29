{ inputs, ... }: {
  hosts.lungo = {
    system = "aarch64-darwin";
    users = [ "michaelbrusegard" ];
    update = {
      role = "mac";
      ssh = "lungo";
    };
  };

  flake.modules.darwin.lungo = {
    imports = with inputs.self.modules.darwin; [
      aerospace
      fleet
      fonts
      home-manager
      homebrew
      jankyborders
      kanata
      localsend
      networking
      nh
      nix
      openssh
      security
      system
      tailscale
      virtualisation
      wallpaper
    ];

    home-manager.sharedModules = [ inputs.self.modules.homeManager.mac ];

    time.timeZone = "America/Los_Angeles";

    system.stateVersion = 5;
  };
}
