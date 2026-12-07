{
  pkgs,
  qmk-firmware,
  wooting-60he-v2,
}:
let
  inherit (pkgs) lib;
  tests = ../../keyboards/tests;
  inherit (wooting-60he-v2.passthru) tinyusb;
  # Each keymap test, and the keyboard whose LAYOUT macro and matrix size its keymap.c needs.
  keymaps = {
    boardsource_lulu_rp2040 = "boardsource/lulu/rp2040";
    foostan_corne_v4_1 = "crkbd/rev4_1/standard";
    wooting_60he_v2 = "wooting_60he_v2";
  };
  cflags = lib.concatStringsSep " " [
    "-std=gnu11 -O1 -g -Wall -Wextra -Werror -DSTM32U595xx"
    "-fsanitize=address,undefined -fno-sanitize-recover=all"
    "-I${tests}/wooting-60he-v2 -Ikeyboards/wooting_60he_v2"
    "-isystem quantum -isystem platforms -isystem platforms/wooting"
    "-isystem lib/chibios/os/common/ext/ST/STM32U5xx -isystem lib/chibios/os/common/ext/ARM/CMSIS/Core/Include"
    "-isystem ${tinyusb}/src"
  ];
in
pkgs.stdenv.mkDerivation {
  name = "keyboard-tests";

  inherit (qmk-firmware) src;

  nativeBuildInputs = [
    pkgs.python3
    pkgs.qmk
  ];

  # The same tree the firmware images build from, plus QMK tests for the keymaps.
  # tests/qmk/split stands in for QMK's split transport, which the tests do not build.
  postPatch =
    qmk-firmware.postPatch
    + wooting-60he-v2.postPatch
    + ''
      cp -r --no-preserve=mode ${tests}/qmk tests/personal
    '';

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR QMK_HOME=$PWD
    ${lib.concatLines (
      lib.mapAttrsToList (test: keyboard: ''
        t=tests/personal/${test}
        qmk generate-keyboard-h -q -kb ${keyboard} -o $t/layout.h
        qmk generate-config-h -q -kb ${keyboard} > $t/generated_config.h
        grep -E '^# +define MATRIX_(ROWS|COLS) ' $t/generated_config.h > $t/matrix_size.h
        # The lighting runs under test with the board's LED layout, and Bootmagic's keys are checked against the keymap.
        grep -E '^# *define RGB_MATRIX_(LED_COUNT|MAXIMUM_BRIGHTNESS|SPLIT|SLEEP)\b' $t/generated_config.h > $t/rgb_matrix_size.h
        grep -E '^# *define BOOTMAGIC_' $t/generated_config.h > $t/bootmagic_keys.h || true
        qmk generate-rules-mk -q -kb ${keyboard} | grep -E '^RGB_MATRIX_' > $t/rgb_matrix.mk
        qmk generate-keyboard-c -q -kb ${keyboard} -o $t/led_config.c
        # The keymaps turn N-key rollover on, which the image only has with the board's nkro feature.
        # grep reads all of qmk's output: with -q it could exit first and fail the pipe on a broken pipe.
        qmk generate-rules-mk -q -kb ${keyboard} | grep -x 'NKRO_ENABLE ?= yes' >/dev/null ||
          { echo "${keyboard} has to enable the nkro feature"; exit 1; }
      '') keymaps
    )}
    make -j$NIX_BUILD_CORES ${toString (map (test: "test:personal/${test}") (lib.attrNames keymaps))}

    w=keyboards/wooting_60he_v2
    # The Hall tests run with the keymap's profile, as QMK includes its config.h in matrix.c.
    profile="-include $w/keymaps/default/config.h"
    cc ${cflags} $profile -o test_hall ${tests}/wooting-60he-v2/test_hall.c $w/hall.c -lm
    cc ${cflags} $profile -include tests/personal/wooting_60he_v2/matrix_size.h -o test_matrix \
      ${tests}/wooting-60he-v2/test_matrix.c $w/{matrix,hall,scan_select,scan_map}.c -lm
    cc ${cflags} -o test_clock ${tests}/wooting-60he-v2/test_clock.c platforms/wooting/clock.c
    # The USB test also presses keys through QMK's report code and protocol/wooting.c,
    # with NKRO as keyboard.json sets it. QMK's own sources are not -Wextra clean.
    qmk generate-rules-mk -q -kb wooting_60he_v2 | grep -x 'NKRO_ENABLE ?= yes' >/dev/null ||
      { echo "keyboard.json has to enable the nkro feature"; exit 1; }
    qmk generate-config-h -q -kb wooting_60he_v2 | grep -E '^# +define NKRO_DEFAULT_ON ' > usb_nkro.h
    cc ${cflags} -Wno-unused-parameter -DNKRO_ENABLE -include usb_nkro.h -isystem tmk_core/protocol -isystem quantum/logging \
      -o test_usb ${tests}/wooting-60he-v2/test_usb.c $w/usb.c tmk_core/protocol/wooting/wooting.c \
      quantum/{action_util,keycode_config,bitwise,logging/debug}.c tmk_core/protocol/{report,host,usb_device_state}.c \
      ${tinyusb}/src/{tusb.c,common/tusb_fifo.c,device/usbd.c,class/hid/hid_device.c}
    cc ${cflags} -o test_noise ${tests}/wooting-60he-v2/test_noise.c
    ./test_hall
    ./test_matrix
    ./test_clock
    ./test_usb
    ./test_noise
    runHook postBuild
  '';

  installPhase = ''
    touch $out
  '';

  dontFixup = true;

  meta = {
    description = "Offline tests of the keyboard firmware: keymaps under QMK, and the Wooting's Hall, ADC, clock, USB and lighting noise code on the host";
    license = lib.licenses.gpl2Plus;
  };
}
