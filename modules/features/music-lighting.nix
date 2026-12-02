{
  flake.modules.homeManager.music-lighting =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      log = "${config.home.homeDirectory}/Library/Logs/music-lighting.log";
    in
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      home.packages = [ pkgs.music-lighting ];

      launchd.agents.music-lighting = {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe pkgs.music-lighting) ];
          EnvironmentVariables.PYTHONUNBUFFERED = "1";
          RunAtLoad = true;
          KeepAlive = true;
          # A background process type would delay the frames.
          ProcessType = "Interactive";
          LimitLoadToSessionType = "Aqua";
          StandardOutPath = log;
          StandardErrorPath = log;
        };
      };
    };
}
