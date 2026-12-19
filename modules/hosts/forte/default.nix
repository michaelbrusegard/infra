{ inputs, ... }: {
  hosts.forte = {
    system = "x86_64-linux";
    users = [ "michaelbrusegard" ];
    update = {
      role = "workstation";
      ssh = "forte";
    };
  };

  flake.modules.nixos.forte = {
    imports = with inputs.self.modules.nixos; [
      automatic-timezone
      desktop
      dialpad
      fleet
      gaming
      yubikey-login
    ];

    local.battery.chargeLimit = 80;

    home-manager.sharedModules = [
      inputs.self.modules.homeManager.local-llm
      inputs.self.modules.homeManager.music-lighting
      {
        local.fleet.enable = true;
        # 4-bit, so the experts that miss the 16 GB of VRAM fit in RAM.
        local.llm.models."qwen4-35b-a3b" = "UD-Q4_K_XL";
      }
    ];

    system.stateVersion = "26.05";
  };
}
