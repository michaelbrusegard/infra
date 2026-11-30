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
  host = ../../keyboards/wooting-60he-v2/host;
  # macOS files a System Audio Recording answer under the app bundle that
  # captures; the identifier, not the store path, names it in the prompt.
  app = "$out/Applications/Wooting Music.app";
  compile = "$CC -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -mmacos-version-min=14.2 -framework Foundation -framework CoreAudio -framework AudioToolbox";
in
stdenv.mkDerivation {
  name = "wooting-music";

  src = lib.fileset.toSource {
    root = host;
    fileset = lib.fileset.unions (
      [
        (host + "/wooting_hid.py")
        (host + "/wooting_music.py")
        (host + "/wooting_music_mac.py")
        (host + "/test_wooting_music.py")
        (host + "/test_wooting_music_mac.py")
      ]
      ++ lib.optionals isDarwin [
        (host + "/wooting_music_tap.m")
        (host + "/test_wooting_music_tap.m")
        (host + "/Info.plist")
      ]
    );
  };

  nativeBuildInputs = [ makeWrapper ] ++ lib.optional isDarwin rcodesign;
  nativeCheckInputs = [ python ];

  dontConfigure = true;
  dontBuild = !isDarwin;

  buildPhase = ''
    runHook preBuild
    ${compile} wooting_music_tap.m -o wooting-music-tap
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    ${lib.optionalString isDarwin ''
      ${compile} test_wooting_music_tap.m -o test-wooting-music-tap
      ./test-wooting-music-tap
      export WOOTING_MUSIC_TAP=$PWD/wooting-music-tap
    ''}
    PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v test_wooting_music test_wooting_music_mac
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out/share/wooting-music wooting_hid.py wooting_music.py wooting_music_mac.py
  ''
  + (
    if isDarwin then
      ''
        install -Dm644 Info.plist "${app}/Contents/Info.plist"
        install -Dm755 wooting-music-tap "${app}/Contents/MacOS/wooting-music-tap"
        makeWrapper ${lib.getExe python} $out/bin/wooting-music \
          --add-flags $out/share/wooting-music/wooting_music_mac.py \
          --set PYTHONDONTWRITEBYTECODE 1 \
          --set WOOTING_MUSIC_TAP "${app}/Contents/MacOS/wooting-music-tap" \
          --set WOOTING_MUSIC_ADAPTER ${adapter}/share/mediaremote-adapter
      ''
    else
      ''
        makeWrapper ${lib.getExe python} $out/bin/wooting-music \
          --add-flags $out/share/wooting-music/wooting_music.py \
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
    mainProgram = "wooting-music";
    platforms = lib.platforms.linux ++ [ "aarch64-darwin" ];
  };
}
