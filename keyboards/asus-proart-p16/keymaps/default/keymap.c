// Every key stock firmware has, at the position stock reads it from,
// sending its normal key, except the F row and the
// bottom row, which work as on a Mac.
//
// The F row sends Mac's functions, and F1-F12 while fn is held: brightness
// down and up, Mission Control, Spotlight (AC Search), Dictation and Do Not
// Disturb, previous, play or pause, next, mute, volume down and up. Linux's
// dictation and do-not-disturb keycodes are past what xkb can name, so those
// two send nothing on their own.
//
// The bottom row sends Mac meaning, as the Corne, Lulu and Wooting do, for
// kanata to read: left to right fn, Control, Option, Cmd, Space, Cmd,
// Option. So stock's Left Ctrl (1 12) is MO(1), Fn (both of stock's
// positions, 0 1 and 2 2) is Left Ctrl, Win (3 1) is Left Alt, Alt (1 3) is
// Left Gui, AltGr (0 3) is Right Gui and Copilot (0 12) is Right Alt.
//
// The numpad, Pause and the JIS and ISO keys are stock positions the H7606
// family's firmware knows; a board without them never presses them. LAYOUT
// lists keys in matrix order, sense by sense, as keyboard.json does.
#include QMK_KEYBOARD_H

const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
    [0] = LAYOUT(
        // sense 0: C Fn Q RAlt KPEnter X V M . RShift , Intl2 Copilot / ' Intl3
        KC_C, KC_LCTL, KC_Q, KC_RGUI, KC_PENT, KC_X, KC_V, KC_M, KC_DOT, KC_RSFT, KC_COMM, KC_INT2, KC_RALT, KC_SLSH, KC_QUOT, KC_INT3,
        // sense 1: KP- KP0 LAlt Space Z B N Down LShift KP* Intl4 LCtrl Up Enter F8
        KC_PMNS, KC_P0, KC_LGUI, KC_SPC, KC_Z, KC_B, KC_N, KC_DOWN, KC_LSFT, KC_PAST, KC_INT4, MO(1), KC_UP, KC_ENT, KC_MPLY,
        // sense 2: KP+ KP9 Fn E F2 G H \ F7 KP8 - PrtSc Right
        KC_PPLS, KC_P9, KC_LCTL, KC_E, KC_BRIU, KC_G, KC_H, KC_BSLS, KC_MPRV, KC_P8, KC_MINS, KC_PSCR, KC_RGHT,
        // sense 3: KP2 LGui Tab F4 F1 T Y O F6 F9 F12 End Pause
        KC_P2, KC_LALT, KC_TAB, KC_WSCH, KC_BRID, KC_T, KC_Y, KC_O, KC_NO, KC_MNXT, KC_VOLU, KC_END, KC_PAUS,
        // sense 4: KP3 KP7 ` Caps S 5 6 F10 F5 Intl1 0 = Del
        KC_P3, KC_P7, KC_GRV, KC_CAPS, KC_S, KC_5, KC_6, KC_MUTE, KC_NO, KC_INT1, KC_0, KC_EQL, KC_DEL,
        // sense 5: KP. Home 1 3 2 4 7 9 8 NUBS P Bksp KP4
        KC_PDOT, KC_HOME, KC_1, KC_3, KC_2, KC_4, KC_7, KC_9, KC_8, KC_NUBS, KC_P, KC_BSPC, KC_P4,
        // sense 6: KP1 PgUp Intl5 F3 W R U F11 I Left [ ] KP5
        KC_P1, KC_PGUP, KC_INT5, KC_MCTL, KC_W, KC_R, KC_U, KC_VOLD, KC_I, KC_LEFT, KC_LBRC, KC_RBRC, KC_P5,
        // sense 7: KP/ NumLock A PgDn Esc F J L K App ; D KP6
        KC_PSLS, KC_NUM, KC_A, KC_PGDN, KC_ESC, KC_F, KC_J, KC_L, KC_K, KC_APP, KC_SCLN, KC_D, KC_P6
    ),
    [1] = LAYOUT(
        // sense 0: C Fn Q RAlt KPEnter X V M . RShift , Intl2 Copilot / ' Intl3
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,
        // sense 1: KP- KP0 LAlt Space Z B N Down LShift KP* Intl4 LCtrl Up Enter F8
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, KC_F8,
        // sense 2: KP+ KP9 Fn E F2 G H \ F7 KP8 - PrtSc Right
        _______, _______, _______, _______, KC_F2, _______, _______, _______, KC_F7, _______, _______, _______, _______,
        // sense 3: KP2 LGui Tab F4 F1 T Y O F6 F9 F12 End Pause
        _______, _______, _______, KC_F4, KC_F1, _______, _______, _______, KC_F6, KC_F9, KC_F12, _______, _______,
        // sense 4: KP3 KP7 ` Caps S 5 6 F10 F5 Intl1 0 = Del
        _______, _______, _______, _______, _______, _______, _______, KC_F10, KC_F5, _______, _______, _______, _______,
        // sense 5: KP. Home 1 3 2 4 7 9 8 NUBS P Bksp KP4
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______,
        // sense 6: KP1 PgUp Intl5 F3 W R U F11 I Left [ ] KP5
        _______, _______, _______, KC_F3, _______, _______, _______, KC_F11, _______, _______, _______, _______, _______,
        // sense 7: KP/ NumLock A PgDn Esc F J L K App ; D KP6
        _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______, _______
    ),
};
