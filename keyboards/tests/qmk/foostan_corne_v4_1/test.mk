# The real keymap's directory comes before tests/test_common, so its keymap.c
# is the one keymap_introspection.c includes. The split transport is faked.
VPATH += keyboards/crkbd/keymaps/personal tests/personal/split

# RGB Matrix as keyboard.json and the keymap's rules.mk enable it, with the
# board's LED layout. The test stands in for the LED driver.
include tests/personal/foostan_corne_v4_1/rgb_matrix.mk
RGB_MATRIX_DRIVER = custom
include keyboards/crkbd/keymaps/personal/rules.mk
SRC += tests/personal/foostan_corne_v4_1/led_config.c

# The image builds with Bootmagic, whose header defaults the keys info.json leaves out.
VPATH += quantum/bootmagic
