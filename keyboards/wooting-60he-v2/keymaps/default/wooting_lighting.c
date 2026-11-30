#include <string.h>

#include QMK_KEYBOARD_H

#include "fn_lighting.h"
#include "lighting.h"
#include "noise.h"
#include "physical.h"
#include "rgb.h"
#include "usb.h"

/*
 * lighting.c on the Wooting, as stock draws profile 0: the noise and the Fn
 * layer by matrix position, trails and input from the switches before Rappy
 * Snappy, white balance, gamma and brightness in the driver, and music
 * from the host's gaming interface.
 */

void lighting_board_layout(lighting_led_t leds[RGB_MATRIX_LED_COUNT]) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            uint8_t led = g_led_config.matrix_co[row][col];
            if (led != NO_LED) {
                leds[led] = (lighting_led_t){.row = row * 16U, .col = col * 16U, .fn = fn_lighting[row][col]};
            }
        }
    }
}

bool lighting_board_fn_shown(void) {
    return fn_lighting_shown();
}

/* Stock lights trails and counts input from the switches, so a key it does not report still does both. */
void lighting_board_presses(matrix_row_t presses[MATRIX_ROWS]) {
    wooting_physical_presses(presses);
}

bool lighting_board_down(void) {
    return wooting_physical_down();
}

uint32_t lighting_board_phase(uint32_t phase, uint16_t moved) {
    return noise_advance(phase, moved, rgb_matrix_config.speed);
}

bool lighting_board_music(music_report_t *report) {
    wooting_music_t music;
    if (!wooting_usb_music(&music)) {
        return false;
    }
    _Static_assert(sizeof music.bands == MUSIC_BANDS, "the host sends a magnitude for every band");
    *report = (music_report_t){
        .playing = music.flags & WOOTING_MUSIC_PLAYING,
        .art     = music.flags & WOOTING_MUSIC_ART,
        .a       = {music.a[0], music.a[1], music.a[2]},
        .b       = {music.b[0], music.b[1], music.b[2]},
        .at      = music.at,
    };
    memcpy(report->bands, music.bands, MUSIC_BANDS);
    return true;
}

void lighting_board_level(uint8_t level) {
    wooting_rgb_level(level);
}

void lighting_board_set(uint8_t led, rgb_t rgb) {
    rgb_matrix_set_color(led, rgb.r, rgb.g, rgb.b);
}
