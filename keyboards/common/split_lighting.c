#include QMK_KEYBOARD_H

#include <stddef.h>
#include <string.h>

#include "bootmagic.h"
#include "fn_palette.h"
#include "layers.h"
#include "lighting.h"
#include "noise.h"
#include "raw_hid.h"
#include "split_lighting.h"
#include "split_util.h"
#include "stock_rgb.h"
#include "sync_timer.h"
#include "transactions.h"

/*
 * lighting.c on a split board. Each half draws its own LEDs, with trails
 * from its own keys, so the halves only need what QMK already sends between
 * them (see split_lighting_config.h), LIGHTING_SYNC for the reveal and
 * LIGHTING_MUSIC_SYNC for the host's music.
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
 * The host's music. It writes a QMK Raw HID report of 32 bytes, with no
 * report ID, to the half with USB: the first 32 bytes of the Wooting's
 * music report, version 2, as the Wooting's usb.h lays it out, so bytes 0
 * to 27 are the same and 28 to 31 are zero. Any other report is ignored,
 * by the same rules as on the Wooting, and nothing is sent back.
 *
 * LIGHTING_MUSIC_SYNC hands the latest report to the other half: bytes 4
 * to 27, when the half with USB heard it, as an id, and how long ago. The
 * other half dates it back by that age, so it expires on both halves
 * together, and keeps the date while the id stays, as a resend of the same
 * report. The half with USB sends when it hears a report, again after the
 * halves reconnect, every MUSIC_HEARTBEAT_MS while music plays, so a half
 * that restarted on its own catches up, and until the other half answers 1.
 * It sends at most once every MUSIC_SYNC_MS, always the latest report.
 */
#define MUSIC_REPORT_SIZE 32
#define MUSIC_FIELDS_AT 4
#define MUSIC_FIELDS_SIZE 24
#define MUSIC_FLAG_PLAYING 0x01
#define MUSIC_FLAG_ART 0x02
/* Just under 30 a second, the host's frame rate. */
#define MUSIC_SYNC_MS 34U
#define MUSIC_HEARTBEAT_MS 250U

typedef struct __attribute__((packed)) {
    uint32_t id;
    uint16_t age;
    uint8_t  fields[MUSIC_FIELDS_SIZE];
} music_sync_t;

_Static_assert(sizeof(music_sync_t) <= RPC_M2S_BUFFER_SIZE, "the music fits one RPC");
_Static_assert(MUSIC_FIELDS_AT + MUSIC_FIELDS_SIZE == 12 + MUSIC_BANDS, "the fields end with the bands");

static bool music_valid(const uint8_t report[MUSIC_REPORT_SIZE]) {
    uint8_t flags = report[4];
    if (memcmp(report, "WML", 3) != 0 || report[3] != 2 || flags & ~(MUSIC_FLAG_PLAYING | MUSIC_FLAG_ART) || flags == MUSIC_FLAG_ART) {
        return false;
    }
    for (uint8_t i = 5; i < MUSIC_REPORT_SIZE; i++) {
        bool zero = i == 5 || i >= 12 + MUSIC_BANDS || !(flags & MUSIC_FLAG_PLAYING) || (i < 12 && !(flags & MUSIC_FLAG_ART));
        if (zero && report[i]) {
            return false;
        }
    }
    return true;
}

/* The latest report on either half, and on the half with USB whether the other half has it. */
static music_report_t music;
static bool           music_heard, music_unsent;
static uint32_t       music_id;

static void music_set(const uint8_t fields[MUSIC_FIELDS_SIZE]) {
    music.playing = fields[0] & MUSIC_FLAG_PLAYING;
    music.art     = fields[0] & MUSIC_FLAG_ART;
    music.a       = (rgb_t){fields[2], fields[3], fields[4]};
    music.b       = (rgb_t){fields[5], fields[6], fields[7]};
    memcpy(music.bands, fields + 8, MUSIC_BANDS);
    music_heard = true;
}

void raw_hid_receive(uint8_t *data, uint8_t length) {
    if (!is_keyboard_master() || length != MUSIC_REPORT_SIZE || !music_valid(data)) {
        return;
    }
    music_set(data + MUSIC_FIELDS_AT);
    music.at     = timer_read32();
    music_id++;
    music_unsent = true;
}

bool lighting_board_music(music_report_t *report) {
    *report = music;
    return music_heard;
}

static void sync_music(void) {
    static uint32_t sent_at, delivered_at;
    if (!music_heard) {
        return;
    }
    if (!is_transport_connected()) {
        music_unsent = true;
        return;
    }
    uint32_t now  = timer_read32();
    bool     live = music.playing && now - music.at <= MUSIC_TIMEOUT_MS;
    if (timer_elapsed32(sent_at) < MUSIC_SYNC_MS || !(music_unsent || (live && now - delivered_at >= MUSIC_HEARTBEAT_MS))) {
        return;
    }
    uint32_t     age = now - music.at;
    music_sync_t msg = {.id = music_id, .age = age > UINT16_MAX ? UINT16_MAX : (uint16_t)age};
    msg.fields[0]    = (music.playing ? MUSIC_FLAG_PLAYING : 0) | (music.art ? MUSIC_FLAG_ART : 0);
    if (music.playing && music.art) {
        uint8_t art[6] = {music.a.r, music.a.g, music.a.b, music.b.r, music.b.g, music.b.b};
        memcpy(msg.fields + 2, art, sizeof(art));
    }
    if (music.playing) {
        memcpy(msg.fields + 8, music.bands, MUSIC_BANDS);
    }
    uint8_t answer = 0;
    sent_at        = now;
    if (transaction_rpc_exec(LIGHTING_MUSIC_SYNC, sizeof(msg), &msg, sizeof(answer), &answer) && answer == 1) {
        music_unsent = false;
        delivered_at = now;
    }
}

/*
 * QMK runs LIGHTING_MUSIC_SYNC's callback in its transport thread, which
 * can stop the main loop at any point, so it hands the message over as a
 * sequence lock: odd while it writes, and split_lighting_task() only takes
 * a copy the count did not move under.
 */
static uint8_t  music_inbox[sizeof(music_sync_t)];
static uint32_t music_inbox_seq;

static void lighting_music_slave(uint8_t size, const void *data, uint8_t reply_size, void *reply) {
    if (reply_size != 1) {
        return;
    }
    *(uint8_t *)reply = 0;
    uint8_t report[MUSIC_REPORT_SIZE] = {'W', 'M', 'L', 2};
    if (size != sizeof(music_sync_t)) {
        return;
    }
    memcpy(report + MUSIC_FIELDS_AT, (const uint8_t *)data + offsetof(music_sync_t, fields), MUSIC_FIELDS_SIZE);
    if (!music_valid(report)) {
        return;
    }
    uint32_t seq = __atomic_load_n(&music_inbox_seq, __ATOMIC_RELAXED) + 1;
    __atomic_store_n(&music_inbox_seq, seq, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    for (uint8_t i = 0; i < sizeof(music_inbox); i++) {
        __atomic_store_n(&music_inbox[i], ((const uint8_t *)data)[i], __ATOMIC_RELAXED);
    }
    __atomic_store_n(&music_inbox_seq, seq + 1, __ATOMIC_RELEASE);
    *(uint8_t *)reply = 1;
}

static bool music_take(music_sync_t *msg) {
    static uint32_t taken;
    uint8_t         copy[sizeof(music_sync_t)];
    for (uint8_t tries = 0; tries < 3; tries++) {
        uint32_t seq = __atomic_load_n(&music_inbox_seq, __ATOMIC_ACQUIRE);
        if (seq == taken) {
            return false;
        }
        if (seq & 1U) {
            continue;
        }
        for (uint8_t i = 0; i < sizeof(copy); i++) {
            copy[i] = __atomic_load_n(&music_inbox[i], __ATOMIC_RELAXED);
        }
        __atomic_thread_fence(__ATOMIC_ACQUIRE);
        if (__atomic_load_n(&music_inbox_seq, __ATOMIC_RELAXED) == seq) {
            taken = seq;
            memcpy(msg, copy, sizeof(copy));
            return true;
        }
    }
    return false;
}

/* A new id is a new report, which music_frame() tells by its date, so two never share one. */
static void hear_music(void) {
    music_sync_t msg;
    if (!music_take(&msg)) {
        return;
    }
    if (!music_heard || msg.id != music_id) {
        uint32_t at = timer_read32() - msg.age;
        music.at    = music_heard && at == music.at ? at - 1 : at;
        music_id    = msg.id;
    }
    music_set(msg.fields);
}

/*
 * N-key rollover from every boot, as the Wooting has it, even where EEPROM
 * saved it off or predates it. It is not written back. QMK still sends six
 * keys to a host that asks for the boot protocol.
 */
void split_lighting_init(void) {
    keymap_config.nkro = true;
    transaction_register_rpc(LIGHTING_SYNC, lighting_sync_slave);
    transaction_register_rpc(LIGHTING_MUSIC_SYNC, lighting_music_slave);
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
        hear_music();
        return;
    }
    /* QMK only sends the other half the time of the last change, which a held key does not make. */
    if (any && last_matrix_activity_elapsed() >= HELD_INPUT_MS) {
        set_activity_timestamps(sync_timer_read32(), last_encoder_activity_time(), last_pointing_device_activity_time());
    }
    sync_reveal();
    sync_music();
}

/*
 * Bootmagic: QMK calls this at power-on when the half's bootloader key is
 * held, just before it jumps to the RP2040's ROM bootloader. QMK's default
 * erases EEPROM, and with it the Lulu's EE_HANDS handedness and the lighting
 * settings, on every flash; this keeps EEPROM and lights the half instead:
 * the held key in LIGHTING_BOOTMAGIC_KEY_COLOUR and the rest in
 * LIGHTING_BOOTMAGIC_COLOUR, red unless the keymap's config.h says
 * otherwise. The held key is the one QMK's bootmagic_should_reset() reads
 * on this half. RGB Matrix has not started yet, so this starts the LED
 * driver. A frame takes about 30 µs per LED, and this waits a millisecond
 * per LED, which the RP2040 driver allows a frame before it gives up on it.
 * The LEDs keep the frame through the jump while they have power.
 */
#ifndef LIGHTING_BOOTMAGIC_COLOUR
#    define LIGHTING_BOOTMAGIC_COLOUR {255, 0, 0}
#endif
#ifndef LIGHTING_BOOTMAGIC_KEY_COLOUR
#    define LIGHTING_BOOTMAGIC_KEY_COLOUR LIGHTING_BOOTMAGIC_COLOUR
#endif

void bootmagic_reset_eeprom(void) {
    uint8_t row = BOOTMAGIC_ROW, col = BOOTMAGIC_COLUMN;
#if defined(BOOTMAGIC_ROW_RIGHT) && defined(BOOTMAGIC_COLUMN_RIGHT)
    if (!is_keyboard_left()) {
        row = BOOTMAGIC_ROW_RIGHT;
        col = BOOTMAGIC_COLUMN_RIGHT;
    }
#endif
    uint8_t key = g_led_config.matrix_co[row][col];
    rgb_matrix_driver.init();
    lighting_board_level(255);
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        lighting_board_set(i, i == key ? (rgb_t)LIGHTING_BOOTMAGIC_KEY_COLOUR : (rgb_t)LIGHTING_BOOTMAGIC_COLOUR);
    }
    rgb_matrix_update_pwm_buffers();
    wait_ms(RGB_MATRIX_LED_COUNT);
}
