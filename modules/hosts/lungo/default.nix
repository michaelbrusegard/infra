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
        # The 8-bit Qwen4 fits in GPU memory but pushes the rest of the Mac into
        # swap while loaded; 6-bit leaves it about 10 GB more.
        local.llm.models = {
          "qwen4-35b-a3b" = "UD-Q6_K_XL";
          "qwen3.8-27b" = "UD-Q4_K_XL";
        };
      }
    ];

    time.timeZone = "America/Los_Angeles";

    system.stateVersion = 5;
  };
}
