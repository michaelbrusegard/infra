{
  lib,
  stdenv,
  callPackage,
  makeWrapper,
  pipewire,
  python3,
  rcodesign,
}:
let
  inherit (stdenv.hostPlatform) isDarwin;
  python = python3.withPackages (
    ps:
    [
      ps.numpy
      ps.pillow
    ]
    ++ lib.optional (!isDarwin) ps.jeepney
  );
  adapter = callPackage ./mediaremote-adapter.nix { };
  keyboards = ../../keyboards;
  host = keyboards + "/music-lighting";
  # The Wooting's HID module also lists the raw HID boards music lighting finds.
  hid = keyboards + "/wooting-60he-v2/host/wooting_hid.py";
  # macOS files a System Audio Recording answer under the app bundle that
  # captures; the identifier, not the store path, names it in the prompt.
  app = "$out/Applications/Music Lighting.app";
  compile = "$CC -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -mmacos-version-min=14.2 -framework Foundation -framework CoreAudio -framework AudioToolbox";
in
stdenv.mkDerivation {
  name = "music-lighting";

  src = lib.fileset.toSource {
    root = keyboards;
    fileset = lib.fileset.unions (
      [
        hid
        (host + "/music_lighting.py")
        (host + "/music_lighting_mac.py")
        (host + "/test_music_lighting.py")
        (host + "/test_music_lighting_mac.py")
      ]
      ++ lib.optionals isDarwin [
        (host + "/music_lighting_tap.m")
        (host + "/test_music_lighting_tap.m")
        (host + "/Info.plist")
      ]
    );
  };
  sourceRoot = "source/music-lighting";

  nativeBuildInputs = [ makeWrapper ] ++ lib.optional isDarwin rcodesign;
  nativeCheckInputs = [ python ];

  dontConfigure = true;
  dontBuild = !isDarwin;

  buildPhase = ''
    runHook preBuild
    ${compile} music_lighting_tap.m -o music-lighting-tap
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    ${lib.optionalString isDarwin ''
      ${compile} test_music_lighting_tap.m -o test-music-lighting-tap
      ./test-music-lighting-tap
      export MUSIC_LIGHTING_TAP=$PWD/music-lighting-tap
    ''}
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=../wooting-60he-v2/host python3 -m unittest -v test_music_lighting test_music_lighting_mac
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out/share/music-lighting ../wooting-60he-v2/host/wooting_hid.py music_lighting.py music_lighting_mac.py
  ''
  + (
    if isDarwin then
      ''
        install -Dm644 Info.plist "${app}/Contents/Info.plist"
        install -Dm755 music-lighting-tap "${app}/Contents/MacOS/music-lighting-tap"
        makeWrapper ${lib.getExe python} $out/bin/music-lighting \
          --add-flags $out/share/music-lighting/music_lighting_mac.py \
          --set PYTHONDONTWRITEBYTECODE 1 \
          --set MUSIC_LIGHTING_TAP "${app}/Contents/MacOS/music-lighting-tap" \
          --set MUSIC_LIGHTING_ADAPTER ${adapter}/share/mediaremote-adapter
      ''
    else
      ''
        makeWrapper ${lib.getExe python} $out/bin/music-lighting \
          --add-flags $out/share/music-lighting/music_lighting.py \
          --set PYTHONDONTWRITEBYTECODE 1 \
          --prefix PATH : ${lib.makeBinPath [ pipewire ]}
      ''
  )
  + ''
    runHook postInstall
  '';

  # Sealing the bundle binds Info.plist and its identifier to the signature,
  # which stripping would otherwise reset to the bare executable's.
  postFixup = lib.optionalString isDarwin ''
    rcodesign sign "${app}"
  '';

  meta = {
    description = "Shows the spectrum of what the playing MPRIS or macOS Now Playing app plays on the Wooting 60HE v2, Corne v4.1 and Lulu RP2040, in its album art's colours";
    mainProgram = "music-lighting";
    platforms = lib.platforms.linux ++ [ "aarch64-darwin" ];
  };
}
