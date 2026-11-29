{
  flake.modules.homeManager.mpv =
    { lib, pkgs, ... }:
    {
      programs.mpv = {
        enable = true;

        config = {
          profile = "high-quality";
          hwdec = "auto-safe";

          scale = "ewa_lanczossharp";
          cscale = "ewa_lanczossharp";
          tscale = "oversample";

          video-sync = "display-resample";
          interpolation = true;

          audio-file-auto = "fuzzy";
          audio-channels = "stereo";

          volume = 80;
          volume-max = 200;

          sub-auto = "fuzzy";
          sub-file-paths = "sub:subtitles:Subtitles";

          osd-level = 1;
          osd-duration = 2000;
          osd-font-size = 32;

          screenshot-format = "png";
          screenshot-png-compression = 8;
          screenshot-directory = "~/Pictures";

          cache = true;
          cache-secs = 60;

          ytdl-format = "bestvideo[height<=?1080]+bestaudio/best";
        }
        # The Mac keeps mpv's own video output.
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          vo = "gpu-next";
        };

        bindings = {
          WHEEL_UP = "add volume 5";
          WHEEL_DOWN = "add volume -5";
          l = "seek 5";
          h = "seek -5";
          j = "seek -60";
          k = "seek 60";
        };
      };

      xdg.mimeApps.defaultApplications = {
        "video/mp4" = [ "mpv.desktop" ];
      };
    };
}
