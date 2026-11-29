{ pkgs, qmk-firmware }:
let
  inherit (pkgs) lib;
  keyboard = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.difference ./. (
      lib.fileset.unions [
        ./default.nix
        (lib.fileset.maybeMissing ./host)
      ]
    );
  };
  # QMK has no TinyUSB of its own; usb.c targets this release.
  tinyusb = pkgs.fetchFromGitHub {
    owner = "hathach";
    repo = "tinyusb";
    tag = "0.21.0";
    hash = "sha256-CgXBdWExxbAOxHE5oXDffxK+5qWFVebjV7e+R9Yxbbk=";
  };
in
pkgs.stdenv.mkDerivation {
  name = "wooting-60he-v2-firmware";

  inherit (qmk-firmware) src;

  nativeBuildInputs = [
    pkgs.gcc-arm-embedded
    pkgs.python3
    pkgs.qmk
  ];

  postPatch = ''
    patchShebangs util
    cp -r --no-preserve=mode ${keyboard} keyboards/wooting_60he_v2
    cp --no-preserve=mode ${../common}/* keyboards/wooting_60he_v2/
    cd keyboards/wooting_60he_v2
    mv platform ../../platforms/wooting
    mv protocol ../../tmk_core/protocol/wooting
    cd -
  '';

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR QMK_HOME=$PWD
    make -j$NIX_BUILD_CORES wooting_60he_v2:default TARGET=wooting-60he-v2 TINYUSB=${tinyusb} SKIP_VERSION=yes
    # QMK and startup.c define these weakly as no-ops; the image needs the real ones.
    symbols=$(arm-none-eabi-nm .build/wooting-60he-v2.elf)
    for symbol in matrix_init_custom matrix_scan_custom OTG_HS_IRQHandler SysTick_Handler ADC1_2_IRQHandler I2C1_EV_IRQHandler I2C1_ER_IRQHandler; do
      grep -q " T $symbol$" <<<"$symbols" ||
        { echo "$symbol is missing from the keyboard sources"; exit 1; }
    done
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out .build/wooting-60he-v2.{elf,hex,bin,map}
    runHook postInstall
  '';

  dontFixup = true;

  passthru = { inherit tinyusb; };

  meta = {
    description = "QMK firmware for the Wooting 60HE v2 with the split space bar";
    homepage = "https://github.com/qmk/qmk_firmware/tree/${qmk-firmware.src.rev}";
    license = lib.licenses.gpl2Plus;
  };
}
