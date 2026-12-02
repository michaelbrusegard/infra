{ inputs, ... }: {
  hosts.lungo = {
    system = "aarch64-darwin";
    users = [ "michaelbrusegard" ];
    update = {
      role = "workstation";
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

    home-manager.sharedModules = [
      inputs.self.modules.homeManager.mac
      inputs.self.modules.homeManager.local-llm
      inputs.self.modules.homeManager.music-lighting
      {
        # The 37 GB 8-bit file fits in GPU memory with room for the context.
        local.llm.models = {
          "qwen3.6-35b-a3b" = "Q8_0";
          "qwen3.8-27b" = "UD-Q4_K_XL";
        };
      }
    ];

    time.timeZone = "America/Los_Angeles";

    system.stateVersion = 5;
  };
}
