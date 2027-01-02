{ inputs, ... }: {
  flake.modules.nixos.michaelbrusegard =
    {
      pkgs,
      config,
      lib,
      isWsl,
      ...
    }:
    {
      imports = with inputs.self.modules.nixos; [
        codex
        t3code
      ];

      users.users.michaelbrusegard = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
          "networkmanager"
          "docker"
          "i2c"
          "input"
        ];
        shell = pkgs.bashInteractive;
        hashedPasswordFile = lib.mkIf (!isWsl) config.secrets.users.michaelbrusegard.hashedPasswordFile;
        openssh.authorizedKeys.keys = config.secrets.users.michaelbrusegard.openssh.authorizedKeys.keys;
      };
      programs = {
        zsh.enable = true;
        # Runs binaries built for other distributions, such as the Node runtime
        # that vite-plus downloads for itself.
        nix-ld.enable = true;
      };
    };

  flake.modules.darwin.michaelbrusegard =
    {
      pkgs,
      config,
      ...
    }:
    {
      imports = with inputs.self.modules.darwin; [
        codex
        t3code
      ];

      # nix-darwin applies the shell only to accounts it owns. Setup Assistant
      # created this one as uid 501; listing it here hands it over, and taking
      # it out again while it is still declared would delete the account.
      users.knownUsers = [ "michaelbrusegard" ];
      users.users.michaelbrusegard = {
        uid = 501;
        home = "/Users/michaelbrusegard";
        shell = pkgs.bashInteractive;
        openssh.authorizedKeys.keys = config.secrets.users.michaelbrusegard.openssh.authorizedKeys.keys;
      };
      # Apple's /bin/zsh cannot read terminfo compiled by Nix, so over ssh from
      # Ghostty it loses cursor movement and echoes every redraw.
      environment.shells = [
        pkgs.bashInteractive
        pkgs.zsh
      ];
      programs.zsh.enable = true;
    };

  flake.modules.homeManager.michaelbrusegard = {
    imports = with inputs.self.modules.homeManager; [
      theme
      ai
      cli-core
      cli-extras
      cloud-credentials
      dev
      git
      helix
      k8s
      nix-tools
      shell
      ssh
      xdg
    ];

    home.stateVersion = "25.11";
  };
}
