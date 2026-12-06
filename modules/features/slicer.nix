{
  flake.modules.homeManager.slicer =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    let
      # Source-built slicers crash in the proprietary Bambu network plugin
      # (nixpkgs#440951); use the upstream AppImages, which ship the expected
      # runtime, with glib-networking/gstreamer/webkitgtk for cloud and camera.
      extraPkgs =
        pkgs: with pkgs; [
          bzip2
          cacert
          glib
          glib-networking
          gst_all_1.gst-plugins-base
          gst_all_1.gst-plugins-good
          gst_all_1.gst-plugins-bad
          libmspack
          libsecret
          libsoup_3
          libtiff
          webkitgtk_4_1
        ];

      profile = ''
        export LD_LIBRARY_PATH="/usr/lib64:/run/opengl-driver/lib:$LD_LIBRARY_PATH"
        export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        export GIO_MODULE_DIR="${pkgs.glib-networking}/lib/gio/modules/"
        # WebKitGTK's DMABUF renderer fails on NVIDIA (GBM EGL init returns
        # EGL_NOT_INITIALIZED), leaving the embedded webview (setup wizard,
        # login, store) blank; disable it so the webview renders while the main
        # 3D viewport keeps GPU acceleration.
        export WEBKIT_DISABLE_DMABUF_RENDERER=1
      '';

      orca-slicer = pkgs.appimageTools.wrapType2 rec {
        pname = "orca-slicer";
        version = "2.5.3";
        src =
          {
            x86_64-linux = pkgs.fetchurl {
              url = "https://github.com/OrcaSlicer/OrcaSlicer/releases/download/v${version}/OrcaSlicer_Linux_AppImage_Ubuntu2404_V${version}.AppImage";
              hash = "sha256-nyZ76w1iZNAybIiGFtKlqBRhrLhH3hxEpaMXizBJuJo=";
            };
            aarch64-linux = pkgs.fetchurl {
              url = "https://github.com/OrcaSlicer/OrcaSlicer/releases/download/v${version}/OrcaSlicer_Linux_AppImage_Ubuntu2404_aarch64_V${version}.AppImage";
              hash = "sha256-yBzLZVPpLRONOmfohwKc+C9/aMRN96bJ/qnrBnX1OBA=";
            };
          }
          .${pkgs.stdenv.hostPlatform.system};
        inherit extraPkgs profile;
        extraInstallCommands =
          let
            contents = pkgs.appimageTools.extract { inherit pname version src; };
          in
          ''
            install -Dm444 ${contents}/com.orcaslicer.OrcaSlicer.desktop $out/share/applications/com.orcaslicer.OrcaSlicer.desktop
            install -Dm444 ${contents}/OrcaSlicer.png $out/share/pixmaps/OrcaSlicer.png
            substituteInPlace $out/share/applications/com.orcaslicer.OrcaSlicer.desktop \
              --replace-fail "Exec=AppRun" "Exec=$out/bin/$pname"
          '';
      };
    in
    {
      home = {
        packages =
          lib.optionals pkgs.stdenv.hostPlatform.isLinux [
            orca-slicer
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            pkgs.brewCasks.orcaslicer
          ];
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence = {
          ${homePersistenceRoot}.directories = [
            ".config/OrcaSlicer"
          ];
        };
      };
    };
}
