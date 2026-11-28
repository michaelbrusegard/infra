{
  lib,
  stdenvNoCC,
  python3,
  geist-font,
  # Cell size in pixels and the font size drawn into it, sized for a 2x screen.
  width ? 16,
  height ? 32,
  size ? 26,
}:
stdenvNoCC.mkDerivation {
  pname = "geist-mono-console";
  inherit (geist-font) version;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = ./generate.py;
  };

  nativeBuildInputs = [
    (python3.withPackages (ps: [
      ps.fonttools
      ps.pillow
    ]))
  ];

  buildPhase = ''
    runHook preBuild
    python3 generate.py ${geist-font}/share/fonts/opentype/GeistMono-Medium.otf geist-mono.psf \
      ${toString width} ${toString height} ${toString size}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm444 geist-mono.psf $out/share/consolefonts/geist-mono.psf
    runHook postInstall
  '';

  meta = {
    description = "Geist Mono as a Linux console font";
    platforms = lib.platforms.linux;
  };
}
