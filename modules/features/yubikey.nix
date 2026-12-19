{
  flake.modules.nixos.yubikey = {
    programs.yubikey-touch-detector.enable = true;
  };

  # The password and a touch on one of these keys, on machines whose disk the
  # TPM unlocks without asking, so the login screen is their only guard.
  # sudo, polkit and sshd keep their own methods: the key is not plugged into
  # a machine reached over SSH.
  flake.modules.nixos.yubikey-login =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      user = "michaelbrusegard";
      # A shared origin lets one registration work on every machine, instead
      # of pam://<hostname>. Register a key with
      # `pamu2fcfg -n -o pam://michaelbrusegard -i pam://michaelbrusegard`.
      origin = "pam://michaelbrusegard";
      credentials = [
        # YubiKey 5C NFC, serial 32206221
        "DEA+MoBgA0H3qq1sUscC1fBiaJC79M7ZBvkw1Y8/yuP17OgwUAlcZxxrGZAOyTnJ49srZgSm95IXE9k4JY/v2w==,nwq/+8lUgcHesbgCHnlZn6KinrTGcssUBYs97uIgBuUYpjfS0vIkYkUmJFDKi1Z4WbJ4dULFO1YdKjPig/jzgA==,es256,+presence"
        # YubiKey 5C, serial 31026072
        "3/qbLwC5d8b+JJtpcxiJvYfRqN+UDsKYtStJrpXNgC336+cp26axqFCvRmttdDgC87h0P/whIh4Rna48F+NNzw==,kUXCj69XudnC5vlctZyvQXZ7wfNEqEsxtCpSUGg/lffD7b9neM3skzZa/G44Cp/ScfL7AiRT2WgGEZwaLgbV0w==,es256,+presence"
        # YubiKey 5C, serial 31026074
        "XaFC+N6xtU5/bdBU50eDpHjAIBIVplRduP87RXjy3kLc/paH8/Ik1KFldjzQ/3F7oORHx7ayJ2b6ajEKxIvFgg==,rzcQajtMoDkMw4UqwmEjxwYRQtFfinM54sPiaNBw84VIcRU6fu6gdkBKaYiG/lJ7ZsVkmxV4UT7HhsF2JqD+oQ==,es256,+presence"
      ];
    in
    {
      security.pam.u2f.settings = {
        authfile = pkgs.writeText "u2f-keys" "${user}:${lib.concatStringsSep ":" credentials}\n";
        inherit origin;
        appid = origin;
        cue = true;
      };

      # Password first, then the touch: the greeter and the lock screen take
      # the password before PAM starts, and a TTY now asks in that order too.
      # The password must not end the stack on its own, so it is required, and
      # the key may only end it once the password has passed.
      security.pam.services =
        lib.genAttrs
          [
            "greetd"
            "desktop-shell"
            "login"
          ]
          (name: {
            u2f = {
              enable = true;
              control = "sufficient";
            };
            rules.auth = {
              unix.control = lib.mkForce "required";
              u2f.order = config.security.pam.services.${name}.rules.auth.unix.order + 10;
            };
          });
    };

  flake.modules.homeManager.yubikey =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.yubikey-manager ];
    };
}
