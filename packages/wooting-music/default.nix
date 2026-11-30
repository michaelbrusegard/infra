{
  lib,
  stdenvNoCC,
  makeWrapper,
  pipewire,
  python3,
}:
let
  python = python3.withPackages (ps: [
    ps.jeepney
    ps.numpy
    ps.pillow
  ]);
  host = ../../keyboards/wooting-60he-v2/host;
in
stdenvNoCC.mkDerivation {
  name = "wooting-music";

  src = lib.fileset.toSource {
    root = host;
    fileset = lib.fileset.unions [
      (host + "/wooting_hid.py")
      (host + "/wooting_music.py")
      (host + "/test_wooting_music.py")
    ];
  };

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python ];

  dontConfigure = true;
  dontBuild = true;

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v test_wooting_music
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out/share/wooting-music wooting_hid.py wooting_music.py
    makeWrapper ${lib.getExe python} $out/bin/wooting-music \
      --add-flags $out/share/wooting-music/wooting_music.py \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --prefix PATH : ${lib.makeBinPath [ pipewire ]}
    runHook postInstall
  '';

  meta = {
    description = "Shows the spectrum of what the playing MPRIS player plays on the Wooting 60HE v2, Corne v4.1 and Lulu RP2040, in its album art's colours";
    mainProgram = "wooting-music";
    platforms = lib.platforms.linux;
  };
}
