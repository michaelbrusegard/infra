#include "lighting.h"

#include "dim.h"
#include "host.h"
#include "keyboard.h"
#include "noise.h"
#include "reveal.h"
#include "stock_rgb.h"
#include "timer.h"
#include "trails.h"

_Static_assert(RGB_MATRIX_MAXIMUM_BRIGHTNESS == 255, "the brightness setting runs from 0 to 255 on every board");

/* QMK only turns the LEDs off while the host sleeps with RGB_MATRIX_SLEEP. */
#ifndef RGB_MATRIX_SLEEP
#    error "Define RGB_MATRIX_SLEEP so the lights go out while the host sleeps."
#endif

/* The key left of A, which lights white while the host has Caps Lock on. */
#if !defined(LIGHTING_CAPS_ROW) || !defined(LIGHTING_CAPS_COL)
#    error "Define LIGHTING_CAPS_ROW and LIGHTING_CAPS_COL as the matrix position of the key left of A."
#endif

static lighting_led_t leds[RGB_MATRIX_LED_COUNT];
static uint32_t       noise_phase;
static uint32_t       last_frame;
/* When the effects last moved on. Stock keeps their clock while the Fn layer hides them. */
static uint32_t last_drawn;
static trail_t  white_trail, cyan_trail;
static dim_t    dim;
static bool     fn_shown;
/* The brightness this frame is drawn at, as lighting_board_level() takes it. */
static uint8_t level;
/* When the last input was, as stock counts it: a key down, or QMK's own input. */
static uint32_t input_at;
/* Kept across the effect restarting, so only a cold start reveals. */
static reveal_t reveal;
#ifdef LIGHTING_MUSIC
static music_t      music;
static music_spot_t spots[RGB_MATRIX_LED_COUNT];

/*
 * Every LED's place on the board, from the physical positions QMK has for
 * them, where a key is 16 units tall and spans halfway to the keys either
 * side of it in its row, and 8 units past its middle at the end of one.
 */
static void place(void) {
    uint8_t min_x = UINT8_MAX, max_x = 0, min_y = UINT8_MAX, max_y = 0;
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        led_point_t p = g_led_config.point[i];
        min_x = p.x < min_x ? p.x : min_x, max_x = p.x > max_x ? p.x : max_x;
        min_y = p.y < min_y ? p.y : min_y, max_y = p.y > max_y ? p.y : max_y;
    }
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        led_point_t p = g_led_config.point[i];
        /* The nearest keys' distances on either side, 0 for none. */
        uint8_t left = 0, right = 0;
        for (uint8_t j = 0; j < RGB_MATRIX_LED_COUNT; j++) {
            led_point_t q = g_led_config.point[j];
            if (q.y != p.y) {
                continue;
            }
            if (q.x < p.x && (!left || p.x - q.x < left)) {
                left = p.x - q.x;
            }
            if (q.x > p.x && (!right || q.x - p.x < right)) {
                right = q.x - p.x;
            }
        }
        uint8_t wide = (left ? left : 16) / 2 + (right ? right : 16) / 2;
        spots[i]     = music_spot(p.x, p.y, min_x, max_x, min_y, max_y, 16, wide);
    }
}
#endif

static void init(void) {
    lighting_board_layout(leds);
    noise_phase = 0;
    last_frame  = g_rgb_timer;
    last_drawn  = g_rgb_timer;
    white_trail = (trail_t){.color = noise_rgb565(TRAIL_WHITE), .speed = TRAIL_WHITE_SPEED};
    cyan_trail  = (trail_t){.color = noise_rgb565(TRAIL_CYAN), .speed = TRAIL_CYAN_SPEED};
    dim_init(&dim, last_input_activity_elapsed());
#ifdef LIGHTING_MUSIC
    music_init(&music);
    place();
#endif
    input_at = timer_read32() - last_input_activity_elapsed();
    /* Presses from before the effect started, such as while the host slept, are stale. */
    matrix_row_t stale[MATRIX_ROWS] = {0};
    lighting_board_presses(stale);
    if (reveal.state == REVEAL_COLD) {
        reveal_init(&reveal, RGB_MATRIX_LED_COUNT);
#ifdef LIGHTING_REVEAL_WAITS
        reveal.state = REVEAL_WAITING;
#else
        reveal_from(&reveal, 0, timer_read32());
#endif
    }
}

bool lighting_reveal_elapsed(uint16_t *elapsed) {
    switch (reveal.state) {
        case REVEAL_RUNNING: {
            uint32_t since = timer_read32() - reveal.at;
            *elapsed       = since > UINT16_MAX ? UINT16_MAX : (uint16_t)since;
            return true;
        }
        case REVEAL_DONE:
            *elapsed = UINT16_MAX;
            return true;
        default:
            return false;
    }
}

void lighting_reveal_from(uint16_t elapsed) {
    if (reveal.state == REVEAL_COLD) {
        reveal_init(&reveal, RGB_MATRIX_LED_COUNT);
    }
    reveal_from(&reveal, elapsed, timer_read32());
}

/*
 * Every key that went down starts both trails, whether it was reported or
 * not. Stock counts a scan with any key down as input, not only changes,
 * and music playing counts too. Returns how long ago the last input was.
 */
static uint32_t input(bool playing) {
    matrix_row_t presses[MATRIX_ROWS] = {0};
    bool         pressed              = false;
    lighting_board_presses(presses);
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        if (!presses[row]) {
            continue;
        }
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            uint8_t led = g_led_config.matrix_co[row][col];
            if (presses[row] >> col & 1U) {
                pressed = true;
                if (led != NO_LED) {
                    trail_press(&white_trail, led);
                    trail_press(&cyan_trail, led);
                }
            }
        }
    }
    uint32_t now = timer_read32(), since = pressed || playing || lighting_board_down() ? 0 : last_input_activity_elapsed();
    if (since < now - input_at) {
        input_at = now - since;
    }
    return now - input_at;
}

/*
 * While the host's Caps Lock is on, stock lights the key its profile binds to
 * Caps Lock in the profile's Caps Lock colour, white, over the effects. Every
 * board lights the key left of A. Drawing the Fn layer covers it, and stock
 * only draws it again under the layer when Caps Lock changes or the
 * brightness is fading. Num and Scroll Lock show nothing, as the profile
 * binds no key to them. Each split half reads the host's LEDs from QMK, which
 * sends them to the half without USB.
 */
static bool caps_on, caps_lit;

static void caps_frame(bool fn) {
    bool caps = host_keyboard_led_state().caps_lock;
    if (fn && !fn_shown) {
        caps_lit = false;
    }
    if (fn && (caps != caps_on || dim.fading)) {
        caps_lit = caps;
    }
    caps_on = caps;
}

static bool caps_shown(uint8_t led) {
    return (fn_shown ? caps_lit : caps_on) && led == g_led_config.matrix_co[LIGHTING_CAPS_ROW][LIGHTING_CAPS_COL];
}

/* What LED `led` shows this frame, before the reveal. */
static rgb_t colour(uint8_t led) {
    if (caps_shown(led)) {
        return noise_rgb565(0xFFFF);
    }
    if (fn_shown) {
        return leds[led].fn;
    }
    uint8_t amount = noise_amount_at(noise_phase, leds[led].row, leds[led].col, NOISE_SCALE);
    rgb_t rgb = noise_blend(noise_rgb565(NOISE_GOLD), noise_rgb565(NOISE_VIOLET), amount);
#ifdef LIGHTING_MUSIC
    rgb = music_colour(&music, spots[led], rgb);
#endif
    rgb       = trail_over(&white_trail, led, rgb);
    return trail_over(&cyan_trail, led, rgb);
}

bool lighting_effect(effect_params_t *params) {
    RGB_MATRIX_USE_LIMITS(led_min, led_max);
    uint32_t now = timer_read32();

    /* init holds for every slice of the first frame. */
    if (params->iter == 0) {
        if (params->init) {
            init();
        }
        uint16_t elapsed = g_rgb_timer - last_frame;
        last_frame       = g_rgb_timer;
        bool playing     = false;
#ifdef LIGHTING_MUSIC
        music_report_t report;
        playing = music_frame(&music, lighting_board_music(&report) ? &report : NULL, now);
#endif
        uint8_t factor = dim_advance(&dim, input(playing), elapsed);
        level          = rgb_matrix_config.hsv.v * factor / RGB_MATRIX_MAXIMUM_BRIGHTNESS;
        lighting_board_level(level);
        /*
         * Stock draws nothing while the lights are off, and draws the Fn layer
         * instead of the effects, which then move on by the whole time it was
         * shown. Time spent dimming under the Fn layer, it drops.
         */
        bool fn = lighting_board_fn_shown();
        caps_frame(fn);
        fn_shown = fn;
        if (dim_paused(&dim) || (fn_shown && dim.fading)) {
            last_drawn = g_rgb_timer;
        } else if (!fn_shown) {
            uint16_t moved = g_rgb_timer - last_drawn;
            last_drawn     = g_rgb_timer;
            noise_phase    = lighting_board_phase(noise_phase, moved);
            trail_advance(&white_trail, moved);
            trail_advance(&cyan_trail, moved);
        }
        reveal_advance(&reveal, now);
    }

    /* At a level the gamma curve takes to 0, as when the lights are off, every colour goes out black, so none is worked out. */
    bool dark = stock_rgb_gamma[level] == 0;
    for (uint8_t i = led_min; i < led_max; i++) {
        RGB_MATRIX_TEST_LED_FLAGS();
        /* The reveal holds back the effects, not the Fn layer. */
        bool  shown = fn_shown || reveal_shown(&reveal, i, now);
        rgb_t rgb   = dark || !shown ? (rgb_t){0, 0, 0} : colour(i);
        lighting_board_set(i, rgb);
    }
    return rgb_matrix_check_finished_leds(led_max);
}
