#include QMK_KEYBOARD_H

#include <string.h>

#include "fn_palette.h"
#include "layers.h"
#include "lighting.h"
#include "noise.h"
#include "split_lighting.h"
#include "split_util.h"
#include "stock_rgb.h"
#include "sync_timer.h"
#include "transactions.h"

/*
 * lighting.c on a split board. Each half draws its own LEDs, with trails
 * from its own keys, so the halves only need what QMK already sends between
 * them (see split_lighting_config.h) and LIGHTING_SYNC for the reveal.
 *
 * The keymap's config.h places the board for the noise: QMK spreads the LED
 * points over x 0 to 224 and y 0 to 64, LIGHTING_WIDTH and LIGHTING_HEIGHT
 * are how many 16ths of a key those spans are, and LIGHTING_TOP_ROW is the
 * Wooting matrix row the top row of keys stands for.
 */

/* How long a key held down counts as fresh input on the other half, as stock counts held keys. */
#define HELD_INPUT_MS 1000U
/* How often the half with USB tries LIGHTING_SYNC again while the other half does not answer. */
#define SYNC_RETRY_MS 100U
/* How long after power-on the half with USB waits for the other half before it reveals alone. */
#define REVEAL_WAIT_MS 3000U

/*
 * A key's role on the Fn layer, in the colour the Wooting's stock layer
 * gives that role: the keys that become arrows blue, numbers and F keys
 * violet, Escape and the key that becomes Delete pink, and the modifiers,
 * Space and Fn grey, each in the shade the Wooting's key with that keycode
 * has, with Fn as the Wooting's space bar Fn. Everything else is off.
 */
static rgb_t fn_colour(keypos_t key) {
    uint16_t base = keymap_key_to_keycode(_BASE, key), fn = keymap_key_to_keycode(_FN, key);
    if (fn == KC_TRNS) {
        fn = base;
    }
    switch (fn) {
        case KC_LEFT:
        case KC_DOWN:
        case KC_UP:
        case KC_RGHT:
            return (rgb_t)FN_BLUE;
        case KC_GRV: /* Fn+Esc */
        case KC_DEL:
            return (rgb_t)FN_PINK;
        case KC_F1 ... KC_F12:
        case KC_1 ... KC_0:
            return (rgb_t)FN_VIOLET;
        case KC_LSFT:
        case KC_LALT:
        case KC_LGUI:
        case KC_SPC:
            return (rgb_t)FN_DARK_GREY;
        case KC_RSFT:
        case KC_LCTL:
        case KC_RCTL:
        case KC_RALT:
        case KC_RGUI:
        case MO(_FN):
            return (rgb_t)FN_GREY;
    }
    return (rgb_t)FN_OFF;
}

/* LEDs with no key, such as the Lulu's underglow, still show the noise where they sit, and nothing in the Fn layer. */
void lighting_board_layout(lighting_led_t leds[RGB_MATRIX_LED_COUNT]) {
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        leds[i] = (lighting_led_t){
            .row = LIGHTING_TOP_ROW * 16U + g_led_config.point[i].y * LIGHTING_HEIGHT / 64U,
            .col = g_led_config.point[i].x * LIGHTING_WIDTH / 224U,
            .fn  = FN_OFF,
        };
    }
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            uint8_t led = g_led_config.matrix_co[row][col];
            if (led != NO_LED) {
                leds[led].fn = fn_colour((keypos_t){.row = row, .col = col});
            }
        }
    }
}

bool lighting_board_fn_shown(void) {
    return layer_state_is(_FN);
}

static matrix_row_t seen[MATRIX_ROWS], pressed[MATRIX_ROWS];
static bool         down;

void lighting_board_presses(matrix_row_t presses[MATRIX_ROWS]) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        presses[row] |= pressed[row];
        pressed[row] = 0;
    }
}

bool lighting_board_down(void) {
    return down;
}

/*
 * Stock adds each frame's time to the phase, rounding down, and the halves'
 * frames do not line up, so they would drift apart. Each half takes the
 * phase from the timer QMK keeps in step between them instead. It moves on
 * while the lights are off or the Fn layer hides it, which stock does not,
 * but nothing shows the noise then.
 */
uint32_t lighting_board_phase(uint32_t phase, uint16_t moved) {
    (void)phase;
    (void)moved;
    return (uint32_t)(((uint64_t)g_rgb_timer * rgb_matrix_config.speed) >> 5);
}

/* The brightness the LEDs are set at, as lighting_pwm() takes it. */
static uint8_t level = 255;

void lighting_board_level(uint8_t next) {
    level = next;
}

void lighting_board_set(uint8_t led, rgb_t rgb) {
    uint8_t pwm[3];
    lighting_pwm(pwm, rgb.r, rgb.g, rgb.b, level);
    rgb_matrix_set_color(led, pwm[0], pwm[1], pwm[2]);
}

/*
 * LIGHTING_SYNC carries how far into the reveal the half with USB is, as
 * lighting_reveal_elapsed() gives it, and the other half answers 1. QMK
 * reports a message that reaches a half before it registers the callback as
 * sent, so only the answer counts. QMK runs the callback in its transport
 * thread, so it only stores the message for split_lighting_task().
 */
static volatile uint16_t sync_elapsed;
static volatile bool     sync_received;

static void lighting_sync_slave(uint8_t size, const void *data, uint8_t reply_size, void *reply) {
    if (size == sizeof(uint16_t) && reply_size == 1) {
        uint16_t elapsed;
        memcpy(&elapsed, data, sizeof(elapsed));
        sync_elapsed      = elapsed;
        sync_received     = true;
        *(uint8_t *)reply = 1;
    }
}

/*
 * N-key rollover from every boot, as the Wooting has it, even where EEPROM
 * saved it off or predates it. It is not written back. QMK still sends six
 * keys to a host that asks for the boot protocol.
 */
void split_lighting_init(void) {
    keymap_config.nkro = true;
    transaction_register_rpc(LIGHTING_SYNC, lighting_sync_slave);
    rgb_matrix_enable_noeeprom();
    rgb_matrix_mode_noeeprom(RGB_MATRIX_CUSTOM_NOISE_TRAILS);
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
    hsv_t hsv = rgb_matrix_get_hsv();
    rgb_matrix_sethsv_noeeprom(hsv.h, hsv.s, RGB_MATRIX_MAXIMUM_BRIGHTNESS);
}

/*
 * Until the other half has the reveal, the half with USB tells it, and it
 * tells it again after the halves reconnect, so a half that restarted on its
 * own joins in. Before that the reveal waits, at most REVEAL_WAIT_MS from
 * power-on, so both halves start it together.
 */
static void sync_reveal(void) {
    static bool     told;
    static uint32_t tried_at;
    uint16_t        elapsed = 0;
    bool            started = lighting_reveal_elapsed(&elapsed);
    if (!is_transport_connected()) {
        told = false;
    } else if (!told && timer_elapsed32(tried_at) >= SYNC_RETRY_MS) {
        uint8_t answer = 0;
        tried_at       = timer_read32();
        told           = transaction_rpc_exec(LIGHTING_SYNC, sizeof(elapsed), &elapsed, sizeof(answer), &answer) && answer == 1;
        if (told && !started) {
            lighting_reveal_from(0);
            started = true;
        }
    }
    if (!started && timer_read32() >= REVEAL_WAIT_MS) {
        lighting_reveal_from(0);
    }
}

void split_lighting_task(void) {
    bool any = false;
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        matrix_row_t now = matrix_get_row(row);
        pressed[row] |= now & ~seen[row];
        seen[row] = now;
        any |= now != 0;
    }
    down = any;

    if (!is_keyboard_master()) {
        if (sync_received) {
            sync_received = false;
            lighting_reveal_from(sync_elapsed);
        }
        return;
    }
    /* QMK only sends the other half the time of the last change, which a held key does not make. */
    if (any && last_matrix_activity_elapsed() >= HELD_INPUT_MS) {
        set_activity_timestamps(sync_timer_read32(), last_encoder_activity_time(), last_pointing_device_activity_time());
    }
    sync_reveal();
}

/*
 * Bootmagic: QMK calls this at power-on when the half's bootloader key is
 * held, just before it jumps to the RP2040's ROM bootloader. QMK's default
 * erases EEPROM, and with it the Lulu's EE_HANDS handedness and the lighting
 * settings, on every flash; this keeps EEPROM and turns the half red
 * instead. RGB Matrix has not started yet, so this starts the LED driver.
 * A frame takes about 30 µs per LED, and this waits a millisecond per LED,
 * which the RP2040 driver allows a frame before it gives up on it. The
 * LEDs keep the frame through the jump while they have power.
 */
void bootmagic_reset_eeprom(void) {
    rgb_matrix_driver.init();
    lighting_board_level(255);
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        lighting_board_set(i, (rgb_t){255, 0, 0});
    }
    rgb_matrix_update_pwm_buffers();
    wait_ms(RGB_MATRIX_LED_COUNT);
}
