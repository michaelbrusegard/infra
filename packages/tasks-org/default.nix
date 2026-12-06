{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  unzip,
  alsa-lib,
  fontconfig,
  freetype,
  glib,
  libGL,
  libx11,
  libxcursor,
  libxext,
  libxi,
  libxkbcommon,
  libxrandr,
  libxrender,
  libxtst,
  stdenv,
  wayland,
  zlib,
}:
let
  pname = "tasks-org";
  version = "15.14.2";
  # A release tagged 15.14 names its files 15.14.0.
  fileVersion = if lib.length (lib.splitString "." version) == 2 then "${version}.0" else version;
  # update.tasks.org keeps only the newest files; the release keeps them all.
  file = name: "https://github.com/tasks/tasks/releases/download/${version}/${name}";

  meta = {
    description = "Open-source to-do list that syncs over CalDAV";
    homepage = "https://tasks.org";
    changelog = "https://github.com/tasks/tasks/releases/tag/${version}";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
    mainProgram = "tasks-org";
  };

  artifact =
    {
      x86_64-linux = {
        name = "linux-amd64.tar.gz";
        hash = "sha256-LebX75/bnlQhwuMABK2fosf/u7svBX/V7zGQopg678w=";
      };
      aarch64-linux = {
        name = "linux-aarch64.tar.gz";
        hash = "sha256-kghj/NN2Z3tPEbfq4/ZEYzfOZfuCX1EuS+dmd14BmEo=";
      };
      x86_64-darwin = {
        name = "mac-amd64.zip";
        hash = "sha256-Nq/yyPF5bFpy5N+oEr4H4pbpTO02Jq56dgVsIeAA0po=";
      };
      aarch64-darwin = {
        name = "mac-aarch64.zip";
        hash = "sha256-Y2Ra5fqh2sYRnnOjapC1QFrX6Y/K+Y6idCI/3GTxsRQ=";
      };
    }
    .${stdenvNoCC.hostPlatform.system};
  src = fetchurl {
    url = file "tasks-org-${fileVersion}-${artifact.name}";
    inherit (artifact) hash;
  };

  # The bundled Java runtime opens these by name: Skia the GL driver, AWT the
  # X11 and Wayland libraries it was not linked against.
  runtimeLibraries = [
    libGL
    libx11
    libxcursor
    libxi
    libxrandr
    libxkbcommon
    wayland
  ];

  linux = stdenvNoCC.mkDerivation {
    inherit
      pname
      version
      src
      meta
      ;

    nativeBuildInputs = [
      autoPatchelfHook
      makeWrapper
    ];
    buildInputs = runtimeLibraries ++ [
      alsa-lib
      fontconfig
      freetype
      glib
      libxext
      libxrender
      libxtst
      stdenv.cc.cc.lib
      zlib
    ];

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/tasks-org $out/bin
      cp -r bin lib $out/lib/tasks-org/
      cp -r share $out/share
      makeWrapper $out/lib/tasks-org/bin/tasks-org $out/bin/tasks-org \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibraries}
      substituteInPlace $out/share/applications/org.tasks.desktop \
        --replace-fail 'Exec=/usr/lib/tasksorg-llc/tasks-org/bin/tasks-org' "Exec=$out/bin/tasks-org"
      runHook postInstall
    '';
  };

  darwin = stdenvNoCC.mkDerivation {
    inherit
      pname
      version
      src
      meta
      ;

    nativeBuildInputs = [ unzip ];
    sourceRoot = ".";
    # The app is signed with a Developer ID and notarized; any change to the
    # bundle would break the signature.
    dontFixup = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/Applications
      cp -R Tasks.org.app $out/Applications/
      runHook postInstall
    '';
  };
in
if stdenvNoCC.hostPlatform.isDarwin then darwin else linux
