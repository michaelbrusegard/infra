#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "color.h"
#include "matrix.h"
#include "rgb_matrix.h"

/*
 * Profile 0 of the Wooting's stock 2.13.1 firmware on any board: the noise,
 * a white trail over it and a cyan trail over that, the Fn layer's palette
 * while Fn is held, the Caps Lock key white while the host has Caps Lock on,
 * and the stock idle dimming, after a power-on reveal. lighting.c is the
 * effect; each board supplies the lighting_board_ hooks, and its config.h
 * RGB_MATRIX_SLEEP and the Caps Lock key's LIGHTING_CAPS_ROW and _COL.
 *
 * Colours go to lighting_board_set() as stock draws them, before white
 * balance and gamma, and the brightness to lighting_board_level() as the
 * brightness setting scaled by idle dimming, 255 being full.
 *
 * A board that defines LIGHTING_MUSIC also shows the host's music as a
 * spectrum over the noise, as music.h describes, and keeps the lights from
 * dimming while it plays.
 */

/* The RGB Matrix effect. */
bool lighting_effect(effect_params_t *params);

/* Whether the power-on reveal has started, and if so how long ago, saturating at UINT16_MAX. */
bool lighting_reveal_elapsed(uint16_t *elapsed);

/*
 * Runs the power-on reveal as if it had started `elapsed` ms ago. A board
 * that defines LIGHTING_REVEAL_WAITS calls this to start it; otherwise it
 * starts on the effect's first frame after a cold start.
 */
void lighting_reveal_from(uint16_t elapsed);

typedef struct {
    /* Where the LED sits for the noise, in 16ths of a key, as the Wooting's matrix rows and columns count. */
    uint16_t row, col;
    /* Its colour in the Fn layer. */
    rgb_t fn;
} lighting_led_t;

void lighting_board_layout(lighting_led_t leds[RGB_MATRIX_LED_COUNT]);

bool lighting_board_fn_shown(void);

/* Adds every key that has gone down since the last call to `presses`, and whether any key is down now. */
void lighting_board_presses(matrix_row_t presses[MATRIX_ROWS]);
bool lighting_board_down(void);

/* The noise's phase after the effects move on by `moved` ms from `phase`. */
uint32_t lighting_board_phase(uint32_t phase, uint16_t moved);

#ifdef LIGHTING_MUSIC
#    include "music.h"

/* The host's latest music report, or false if none came since it configured the board. */
bool lighting_board_music(music_report_t *report);
#endif

void lighting_board_level(uint8_t level);
void lighting_board_set(uint8_t led, rgb_t rgb);
