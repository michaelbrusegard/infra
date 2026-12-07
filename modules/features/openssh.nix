{
  flake.modules.nixos.openssh =
    {
      config,
      lib,
      isWsl,
      ...
    }:
    {
      services.openssh = {
        enable = true;
        openFirewall = true;
        startWhenNeeded = true;
        inherit (config.secrets.openssh) ports;
        authorizedKeysInHomedir = false;
        hostKeys = [
          {
            path = "/etc/ssh/ssh_host_ed25519_key";
            type = "ed25519";
          }
        ];
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
        };
      };
      services.fail2ban = {
        enable = true;
        bantime = "1h";
        # Remote logins to LAN hosts all jump through a router, so banning a
        # private address would lock everyone out.
        ignoreIP = [
          "10.0.0.0/8"
          "fd7a:115c:a1e0::/48"
        ];
        # OpenSSH logs logins from sshd-session, and startWhenNeeded runs each
        # connection as an sshd@ unit, so the filter's own match sees none.
        jails.sshd.settings.journalmatch = "_COMM=sshd + _COMM=sshd-session";
      };
    }
    // lib.optionalAttrs (!isWsl) {
      environment.persistence."/persistent".directories = [
        "/var/lib/fail2ban"
      ];
    };

  flake.modules.darwin.openssh = {
    services.openssh = {
      enable = true;
      # Apple's launchd socket owns the listener and always exposes SSH on port
      # 22; a Port directive here only affects standalone sshd invocations.
      extraConfig = ''
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PermitRootLogin no
        # T3 Code on other machines links to this one through a forward to its
        # server (modules/features/ai/t3code.nix); nothing else is reachable.
        AllowTcpForwarding local
        PermitOpen 127.0.0.1:3773
        X11Forwarding no
      '';
    };
  };
}
