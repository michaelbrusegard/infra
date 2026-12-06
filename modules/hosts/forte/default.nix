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
    ];

    local.battery.chargeLimit = 80;

    home-manager.sharedModules = [
      inputs.self.modules.homeManager.local-llm
      {
        local.fleet.enable = true;
        # 4-bit, so the experts that miss the 16 GB of VRAM fit in RAM. A dense
        # model like Qwen3.8 27B does not fit and is too slow split.
        local.llm.models."qwen3.6-35b-a3b" = "UD-Q4_K_XL";
      }
    ];

    system.stateVersion = "26.05";
  };
}
