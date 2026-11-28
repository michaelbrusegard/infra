{ pkgs }:
let
  inherit (pkgs) lib;
  rev = "261e936c14c7b732a2fd6c9bd2a5ac4f405a987f";
  targets = {
    foostan-corne-v4-1 = "crkbd/rev4_1/standard:personal";
    boardsource-lulu-rp2040 = "boardsource/lulu/rp2040:personal";
    # The side-specific images set handedness once in each half's EEPROM.
    boardsource-lulu-rp2040-left = "boardsource/lulu/rp2040:personal EXTRAFLAGS=-DINIT_EE_HANDS_LEFT";
    boardsource-lulu-rp2040-right = "boardsource/lulu/rp2040:personal EXTRAFLAGS=-DINIT_EE_HANDS_RIGHT";
  };
in
pkgs.stdenv.mkDerivation {
  name = "qmk-firmware";

  src = pkgs.fetchFromGitHub {
    owner = "qmk";
    repo = "qmk_firmware";
    inherit rev;
    fetchSubmodules = true;
    hash = "sha256-pqQL3Zm3MAAyX+E+Gjo1YbO5OZZPZW+e+qWS5r/ZhVY=";
  };

  nativeBuildInputs = [
    pkgs.python3
    pkgs.qmk
  ];

  postPatch = ''
    patchShebangs util
    cp -r --no-preserve=mode ${../../keyboards/foostan-corne-v4-1} keyboards/crkbd/keymaps/personal
    cp -r --no-preserve=mode ${../../keyboards/boardsource-lulu-rp2040} keyboards/boardsource/lulu/keymaps/personal
    # The lighting shared with the Wooting builds beside each keymap.
    for keymap in keyboards/crkbd/keymaps/personal keyboards/boardsource/lulu/keymaps/personal; do
      cp --no-preserve=mode ${../../keyboards/common}/* $keymap/
    done
  '';

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR QMK_HOME=$PWD
    ${lib.concatLines (
      lib.mapAttrsToList (name: target: ''
        make -j$NIX_BUILD_CORES ${target} TARGET=${name} SKIP_VERSION=yes
      '') targets
    )}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out ${toString (map (name: "${name}.uf2") (lib.attrNames targets))}
    runHook postInstall
  '';

  dontFixup = true;

  meta = {
    description = "QMK firmware for the foostan Corne v4.1 and Boardsource Lulu RP2040";
    homepage = "https://github.com/qmk/qmk_firmware/tree/${rev}";
    license = lib.licenses.gpl2Plus;
  };
}
