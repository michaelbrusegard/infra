{ pkgs }:
let
  python = pkgs.python3.withPackages (ps: [ ps.mcp ]);
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "images";
  version = "1.0.0";
  src = ./.;
  nativeBuildInputs = [ pkgs.makeWrapper ];
  dontConfigure = true;
  dontBuild = true;
  doCheck = true;
  checkPhase = ''
    ${python.interpreter} -m unittest discover -v
  '';
  installPhase = ''
    install -Dm644 images.py $out/libexec/images/images.py
    makeWrapper ${python.interpreter} $out/bin/images \
      --add-flags "$out/libexec/images/images.py"
  '';
  meta = {
    description = "Generate and edit images through the shared NetBird AI gateway";
    mainProgram = "images";
    platforms = pkgs.lib.platforms.unix;
  };
}
