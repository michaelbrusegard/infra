{ pkgs, qmk-firmware }:
let
  inherit (pkgs) lib;
  keyboard = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.difference ./. (
      lib.fileset.unions [
        ./default.nix
        ./host
      ]
    );
  };
  # Andes' GCC 4.9.4 for the IT8252's NDS32 core. Its binutils, gdb and
  # simulator are dynamic i386 binaries; the C libraries are never linked.
  toolchain = pkgs.stdenv.mkDerivation {
    name = "nds32le-elf-mculib-v3";

    src = pkgs.fetchurl {
      url = "https://github.com/andestech/Andes-Development-Kit/releases/download/ast-v3_2_5-release-linux/nds32le-elf-mculib-v3.txz";
      hash = "sha256-zcB+sHSfnmG+uiWIJbyCo42AYVxDiYQTuOEIbV0C2iM=";
    };

    nativeBuildInputs = [
      pkgs.file
      pkgs.patchelf
    ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      find nds32le-elf/lib -mindepth 1 -maxdepth 1 -type d -not -name ldscripts -exec rm -r {} +
      cp -r . $out
      find $out -type f -perm -u+x -print0 | while IFS= read -r -d "" f; do
        info=$(file -b "$f")
        [[ $info == *"ELF 32-bit"*"dynamically linked"* ]] || continue
        [[ $info == *executable* ]] && patchelf --set-interpreter ${pkgs.pkgsi686Linux.glibc}/lib/ld-linux.so.2 "$f"
        patchelf --set-rpath ${
          lib.makeLibraryPath [
            pkgs.pkgsi686Linux.glibc
            pkgs.pkgsi686Linux.zlib
          ]
        } "$f"
      done
      runHook postInstall
    '';

    dontFixup = true;

    meta.platforms = [ "x86_64-linux" ];
  };
in
pkgs.stdenv.mkDerivation {
  name = "asus-proart-p16-firmware";

  inherit (qmk-firmware) src;

  nativeBuildInputs = [
    toolchain
    pkgs.python3
    pkgs.qmk
  ];

  postPatch = ''
    patchShebangs util
    cp -r --no-preserve=mode ${keyboard} keyboards/asus_proart_p16
    cp --no-preserve=mode ${../common}/{dim.h,stock_rgb.h} keyboards/asus_proart_p16/
    cd keyboards/asus_proart_p16
    mv platform ../../platforms/nds32
    mv protocol ../../tmk_core/protocol/it8252
    cd -
    # QMK's CLI refuses a keyboard.json whose processor it doesn't know.
    sed -i 's/^\( *\)"attiny85",$/\1"attiny85",\n\1"it8252",/' data/schemas/keyboard.jsonschema
    grep -q '"it8252"' data/schemas/keyboard.jsonschema
  '';

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR QMK_HOME=$PWD
    make -j$NIX_BUILD_CORES asus_proart_p16:default TARGET=asus-proart-p16 SKIP_VERSION=yes
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out .build/asus-proart-p16.{elf,map}
    runHook postInstall
  '';

  dontFixup = true;

  passthru = { inherit toolchain; };

  meta = {
    description = "QMK firmware for the ASUS ProArt P16's built-in keyboard, for slot B of its IT8252";
    homepage = "https://github.com/qmk/qmk_firmware/tree/${qmk-firmware.src.rev}";
    license = lib.licenses.gpl2Plus;
    platforms = [ "x86_64-linux" ];
  };
}
