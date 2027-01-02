{
  dockerTools,
  hermes-agent,
  pkgs,
  runCommand,
}:
let
  ardiaCli = pkgs.callPackage ./ardia-cli.nix { };

  bitwardenCli = pkgs.callPackage ./bitwarden-cli.nix { };

  inherit (import ../craft-apps { inherit pkgs; }) filmcraft;

  # For text burned into videos. Without this nothing in the image finds a font.
  fontsConf = pkgs.makeFontsConf {
    fontDirectories = with pkgs; [
      dejavu_fonts
      inter
      noto-fonts-color-emoji
    ];
  };

  markitdownPptxDependencies = with pkgs.python3Packages; [
    beautifulsoup4
    charset-normalizer
    defusedxml
    lxml
    magika
    markdownify
    pathvalidate
    puremagic
    python-pptx
    requests
  ];

  markitdownPptx = pkgs.python3Packages.markitdown.overridePythonAttrs {
    dependencies = markitdownPptxDependencies;
    doCheck = false;
    nativeCheckInputs = [ ];
  };

  pythonTools = pkgs.python3.withPackages (pythonPackages: [
    pythonPackages.defusedxml
    pythonPackages.ipykernel
    pythonPackages.jupyter
    markitdownPptx
    pythonPackages.nbformat
    pythonPackages.pillow
    pythonPackages.pymupdf
    pythonPackages.pymupdf4llm
    pythonPackages.python-docx
    pythonPackages.python-pptx
    pythonPackages.requests
    pythonPackages.websocket-client
    pythonPackages.youtube-transcript-api
  ]);

  mobileMcp = pkgs.callPackage ./mobile-mcp.nix { };

  nodeTools = pkgs.buildNpmPackage {
    pname = "hermes-agent-node-tools";
    version = "1.0.0";
    src = ./node-tools;
    # Renovate maintains the lockfile, so derive the deps from it instead of
    # pinning an npmDepsHash that each lockfile update would break.
    npmDeps = pkgs.importNpmLock { npmRoot = ./node-tools; };
    inherit (pkgs.importNpmLock) npmConfigHook;
    dontNpmBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/node_modules"
      cp -R node_modules/. "$out/lib/node_modules/"
      runHook postInstall
    '';
  };

  tools = pkgs.buildEnv {
    name = "hermes-agent-tools";
    paths = with pkgs; [
      android-tools
      ardiaCli
      bashInteractive
      bind
      bitwardenCli
      cacert
      coreutils
      curl
      exiftool
      ffmpeg
      file
      filmcraft
      findutils
      fluxcd
      gh
      git
      gnugrep
      gnused
      gnutar
      himalaya
      imagemagick
      jq
      kubectl
      kubernetes-helm
      libreoffice-fresh
      mobileMcp
      netcat
      nodejs-slim
      ocrmypdf
      openssh
      opentofu
      poppler-utils
      ripgrep
      socat
      stern
      tesseract
      tzdata
      unzip
      uv
      which
      whisper-cpp
      yq-go
      yt-dlp
      zip
      pythonTools
    ];
    pathsToLink = [
      "/bin"
      "/etc/ssl/certs"
      "/share"
    ];
  };

  root = runCommand "hermes-agent-root" { } ''
    mkdir -p "$out/etc" "$out/opt/data/workspace" "$out/opt/hermes" "$out/tmp"
    ln -s ${ardiaCli}/share/ardia/skills "$out/opt/hermes/skills"
    cat > "$out/etc/passwd" <<'EOF'
    root:x:0:0:root:/root:/bin/bash
    hermes:x:10000:10000:Hermes Agent:/opt/data:/bin/bash
    EOF
    cat > "$out/etc/group" <<'EOF'
    root:x:0:
    hermes:x:10000:
    EOF
    chmod 1777 "$out/tmp"
  '';
in
dockerTools.buildLayeredImage {
  name = "ghcr.io/michaelbrusegard/hermes-agent";
  tag = "nix";
  # Keep the overlay chain shallow enough for k3s containerd. The default
  # 100-layer image consistently fails while applying layer 94.
  maxLayers = 40;
  contents = [
    hermes-agent
    nodeTools
    tools
    root
  ];
  config = {
    Entrypoint = [ "${hermes-agent}/bin/hermes" ];
    Env = [
      "HOME=/opt/data"
      "HERMES_HOME=/opt/data"
      "PATH=/opt/data/scripts:${tools}/bin:${hermes-agent}/bin"
      "NODE_PATH=${nodeTools}/lib/node_modules"
      "FONTCONFIG_FILE=${fontsConf}"
      "UV_PYTHON_DOWNLOADS=never"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
      "TZ=America/Los_Angeles"
      "TZDIR=${pkgs.tzdata}/share/zoneinfo"
      "LANG=en_US.UTF-8"
      "PYTHONDONTWRITEBYTECODE=1"
      "PIP_DISABLE_PIP_VERSION_CHECK=1"
    ];
    User = "10000:10000";
    WorkingDir = "/opt/data/workspace";
    Labels = {
      "org.opencontainers.image.description" = "Hermes Agent with a fully declarative Nix toolchain";
      "org.opencontainers.image.source" = "https://github.com/michaelbrusegard/infra";
    };
  };
}
