{ inputs, ... }: {
  flake.modules.nixos.workstation.imports = with inputs.self.modules.nixos; [
    base
    theme
    home-manager
    ssh-agent
    virtualisation
  ];
}
