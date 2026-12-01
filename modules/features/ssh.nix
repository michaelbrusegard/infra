{
  flake.modules.homeManager.ssh =
    {
      config,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    {
      home = lib.optionalAttrs (homePersistenceRoot != null) {
        # OpenSSH replaces known_hosts using a hard-linked .old backup. Persist the
        # directory so both files live on the same filesystem.
        persistence.${homePersistenceRoot}.directories = [
          ".ssh"
        ];
      };

      programs.ssh = {
        enable = true;
        enableDefaultConfig = false;

        settings = {
          "*" = {
            IdentitiesOnly = true;
            HashKnownHosts = true;
            AddKeysToAgent = "yes";
            ServerAliveInterval = 5;
            # ssh tries a host's addresses one at a time, so on a network that
            # hands out IPv6 but does not route it, it would wait out the TCP
            # timeout on IPv6 before trying IPv4.
            ConnectTimeout = 5;
          };

          git = {
            header = "Host github.com";
            User = "git";
            IdentityFile = config.secrets.ssh.gitKeyFile;
          };
        }
        // config.secrets.ssh.hostSettings
        // config.secrets.ssh.deploySettings
        // config.secrets.ssh.questSettings;
      };
    };
}
