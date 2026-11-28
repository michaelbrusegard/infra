# The real keymap's directory comes before tests/test_common, so its keymap.c
# is the one keymap_introspection.c includes.
VPATH += keyboards/wooting_60he_v2/keymaps/default keyboards/wooting_60he_v2

# RGB Matrix as keyboard.json and the keymap's rules.mk enable it, with
# keyboard.json's LED layout. The test stands in for the LED driver.
include tests/personal/wooting_60he_v2/rgb_matrix.mk
include keyboards/wooting_60he_v2/keymaps/default/rules.mk
SRC += tests/personal/wooting_60he_v2/led_config.c
