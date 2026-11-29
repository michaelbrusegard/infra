#include QMK_KEYBOARD_H

#include "layers.h"
#include "physical.h"
#include "usb.h"

enum keycodes {
  FN = SAFE_RANGE,
  ESC_CAPS,
};

// The split space bar is Space, Fn and Backspace, left to right.
const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
  [_BASE] = LAYOUT(
    KC_ESC,  KC_1,    KC_2,    KC_3,    KC_4,    KC_5,    KC_6,    KC_7,    KC_8,    KC_9,    KC_0,    KC_MINS, KC_EQL,  KC_BSPC,
    KC_TAB,  KC_Q,    KC_W,    KC_E,    KC_R,    KC_T,    KC_Y,    KC_U,    KC_I,    KC_O,    KC_P,    KC_LBRC, KC_RBRC, KC_BSLS,
    ESC_CAPS,KC_A,    KC_S,    KC_D,    KC_F,    KC_G,    KC_H,    KC_J,    KC_K,    KC_L,    KC_SCLN, KC_QUOT,          KC_ENT,
    KC_LSFT,          KC_Z,    KC_X,    KC_C,    KC_V,    KC_B,    KC_N,    KC_M,    KC_COMM, KC_DOT,  KC_SLSH,          KC_RSFT,
    KC_LCTL, KC_LALT, KC_LGUI,          KC_SPC,           FN,               KC_BSPC,          KC_RGUI, KC_RALT, KC_RCTL, FN
  ),
  // A/S/D/F pass through so home-row modifiers combine with the arrows.
  [_FN] = LAYOUT(
    KC_GRV,  KC_F1,   KC_F2,   KC_F3,   KC_F4,   KC_F5,   KC_F6,   KC_F7,   KC_F8,   KC_F9,   KC_F10,  KC_F11,  KC_F12,  KC_DEL,
    XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX,
    KC_GRV,  _______, _______, _______, _______, XXXXXXX, KC_LEFT, KC_DOWN, KC_UP,   KC_RGHT, XXXXXXX, XXXXXXX,          XXXXXXX,
    KC_LSFT,          XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX, XXXXXXX,          KC_RSFT,
    KC_LCTL, _______, _______,          KC_SPC,           FN,               KC_DEL,           _______, _______, KC_RCTL, FN
  ),
};

// MO() would drop the layer when either Fn key is released, so count them.
static uint8_t fn_held;

// Caps Lock is only for games. The release matches the press even if the
// host switches mode while the key is down.
static uint16_t esc_caps_sent;

bool process_record_user(uint16_t keycode, keyrecord_t *record) {
  switch (keycode) {
    case FN:
      if (record->event.pressed) {
        fn_held++;
      } else if (fn_held > 0) {
        fn_held--;
      }
      if (fn_held > 0) {
        layer_on(_FN);
      } else {
        layer_off(_FN);
      }
      return false;
    case ESC_CAPS:
      if (record->event.pressed) {
        esc_caps_sent = wooting_usb_gaming() ? KC_CAPS : KC_ESC;
        register_code(esc_caps_sent);
      } else {
        unregister_code(esc_caps_sent);
      }
      return false;
  }
  return true;
}
