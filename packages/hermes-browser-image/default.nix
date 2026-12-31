{
  dockerTools,
  pkgs,
  runCommand,
}:
let
  ardia = pkgs.callPackage ./ardia.nix { };
  ardiaContents = pkgs.appimageTools.extract { inherit (ardia) pname version src; };

  # The AppImage's own launcher runs Ardia inside bubblewrap, which an
  # unprivileged container cannot start, so run its Chromium build directly.
  ardiaBrowser = pkgs.stdenv.mkDerivation {
    pname = "ardia-browser";
    inherit (ardia) version;
    src = ardiaContents;
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = with pkgs; [
      alsa-lib
      at-spi2-atk
      at-spi2-core
      atk
      bash
      cairo
      cups
      dbus
      expat
      glib
      libgbm
      libgcc
      libx11
      libxcb
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxkbcommon
      libxrandr
      nspr
      nss
      pango
      systemdLibs
    ];
    # Chromium loads these at run time rather than linking them.
    runtimeDependencies = with pkgs; [
      gtk3
      libGL
      libva
      pciutils
    ];
    # The app's own library looks for the Vulkan loader Ardia brings next to it.
    appendRunpaths = [ "$ORIGIN" ];
    # Ardia's Qt shims are for Qt desktops; Chromium skips them when Qt is
    # missing.
    autoPatchelfIgnoreMissingDeps = [
      "libQt5Core.so.5"
      "libQt5Gui.so.5"
      "libQt5Widgets.so.5"
      "libQt6Core.so.6"
      "libQt6Gui.so.6"
      "libQt6Widgets.so.6"
    ];
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib" "$out/bin"
      cp -R lib/ardia "$out/lib/ardia"
      ln -s "$out/lib/ardia/ardia-launch" "$out/bin/ardia"
      runHook postInstall
    '';
  };

  browserPolicy = pkgs.writeText "hermes-browser.json" (
    builtins.toJSON {
      DefaultBrowserSettingEnabled = false;
      DownloadDirectory = "/opt/browser-files";
      PromptForDownloadLocation = false;
    }
  );

  novncDefaults = pkgs.writeText "defaults.json" "{}";
  novncMandatory = pkgs.writeText "mandatory.json" (
    builtins.toJSON {
      autoconnect = true;
      reconnect = true;
      resize = "scale";
      view_only = false;
    }
  );
  novncWeb = runCommand "hermes-novnc-web" { } ''
    cp -r ${pkgs.novnc}/share/webapps/novnc "$out"
    chmod -R u+w "$out"
    cp ${novncDefaults} "$out/defaults.json"
    cp ${novncMandatory} "$out/mandatory.json"
  '';

  fontconfigFile = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [
      dejavu_fonts
      liberation_ttf
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
    ];
  };

  browserLauncher = pkgs.writeShellApplication {
    name = "ardia-browser";
    runtimeInputs = with pkgs; [
      ardiaBrowser
      coreutils
      gnugrep
      novnc
      util-linux
      x11vnc
      xkbcomp
      xkeyboard_config
      xorg-server
    ];
    text = ''
      export DISPLAY=:99
      export XKB_CONFIG_ROOT=${pkgs.xkeyboard_config}/share/X11/xkb
      # Ardia draws its own window with Vulkan and opens no tabs without it.
      # The container has no GPU, so Mesa renders it on the CPU. Ardia's own
      # SwiftShader can too, but so slowly that pages hardly load.
      export VK_DRIVER_FILES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json
      mkdir -p /tmp/.X11-unix
      rm -f /tmp/.X99-lock /tmp/.X11-unix/X99

      Xvfb "$DISPLAY" -screen 0 1440x900x24 -xkbdir "$XKB_CONFIG_ROOT" \
        -nolisten tcp -noreset -ac &
      for _ in $(seq 1 50); do
        [ -S /tmp/.X11-unix/X99 ] && break
        sleep 0.1
      done
      x11vnc -display "$DISPLAY" -localhost -forever -shared -nopw \
        -rfbport 5901 -quiet &
      novnc --listen 127.0.0.1:6080 --vnc 127.0.0.1:5901 \
        --web ${novncWeb} --file-only &

      # Ardia keeps its own state in this folder and Chromium's profile in
      # Chromium below it. Before 0.2.53 the profile was the folder itself.
      export ARDIA_DATA_DIR="$HOME/ardia"
      profile="$ARDIA_DATA_DIR/Chromium"
      if [ -e "$ARDIA_DATA_DIR/Local State" ]; then
        mv "$ARDIA_DATA_DIR" "$HOME/ardia-profile"
      fi
      mkdir -p "$ARDIA_DATA_DIR"
      if [ -e "$HOME/ardia-profile" ]; then
        mv -T "$HOME/ardia-profile" "$profile"
      fi

      # The profile volume keeps the lock and control socket a killed Ardia
      # left behind. The lock names the old container's host and so stops
      # this start, and the probes take the socket as the sign Ardia is up.
      rm -f "$profile/SingletonLock" "$profile/SingletonCookie" \
        "$profile/SingletonSocket" "$ARDIA_DATA_DIR/ArdiaControl.sock"

      # Ardia exits the container with it; Kubernetes restarts the pod's
      # browser rather than a loop in here.
      trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
      ardia \
        --user-data-dir="$profile" \
        --window-position=0,0 \
        --ozone-platform=x11 \
        --window-size=1440,900 \
        --force-device-scale-factor=1 \
        --use-gl=angle \
        --use-angle=swiftshader-webgl \
        --enable-unsafe-swiftshader \
        --no-first-run \
        --no-default-browser-check \
        "$@"
    '';
  };

  androidViewer = pkgs.writeShellApplication {
    name = "android-viewer";
    runtimeInputs = [ pkgs.novnc ];
    text = ''
      exec novnc \
        --listen "''${ANDROID_VIEW_LISTEN:-0.0.0.0:6081}" \
        --vnc "''${ANDROID_VIEW_VNC:-127.0.0.1:5900}" \
        --web ${novncWeb} \
        --file-only
    '';
  };

  tools = pkgs.buildEnv {
    name = "hermes-browser-tools";
    paths = with pkgs; [
      bash
      androidViewer
      browserLauncher
      cacert
      coreutils
      curl
      gnugrep
      procps
      tzdata
    ];
    pathsToLink = [
      "/bin"
      "/etc/ssl/certs"
      "/share"
    ];
  };

  root = runCommand "hermes-browser-root" { } ''
    mkdir -p \
      "$out/etc/chromium/policies/managed" \
      "$out/opt/browser" \
      "$out/opt/browser-files" \
      "$out/tmp"
    ln -s ${fontconfigFile} "$out/etc/fonts.conf"
    cp ${browserPolicy} "$out/etc/chromium/policies/managed/hermes-browser.json"
    cat > "$out/etc/passwd" <<'EOF'
    root:x:0:0:root:/root:/noshell
    browser:x:10000:10000:Hermes Browser:/opt/browser:/noshell
    EOF
    cat > "$out/etc/group" <<'EOF'
    root:x:0:
    browser:x:10000:
    EOF
  '';
in
dockerTools.buildLayeredImage {
  name = "ghcr.io/michaelbrusegard/hermes-browser";
  tag = "nix";
  contents = [
    tools
    root
  ];
  fakeRootCommands = ''
    chown 10000:10000 ./opt/browser ./opt/browser-files
    chmod 0755 ./opt/browser ./opt/browser-files
    chmod 1777 ./tmp
  '';
  config = {
    Entrypoint = [ "${browserLauncher}/bin/ardia-browser" ];
    Env = [
      "HOME=/opt/browser"
      "PATH=${tools}/bin"
      "FONTCONFIG_FILE=/etc/fonts.conf"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
      "TZ=America/Los_Angeles"
      "TZDIR=${pkgs.tzdata}/share/zoneinfo"
      "LANG=en_US.UTF-8"
      "DO_NOT_TRACK=1"
    ];
    User = "10000:10000";
    WorkingDir = "/opt/browser";
    Labels = {
      "org.opencontainers.image.description" = "Ardia and Android display sidecars for Hermes Agent";
      "org.opencontainers.image.source" = "https://github.com/michaelbrusegard/infra";
    };
  };
}
