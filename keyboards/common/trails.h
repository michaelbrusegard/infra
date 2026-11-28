#pragma once

#include <stdint.h>

#include "color.h"
#include "stock_rgb.h"

/*
 * The Key Trail effect of the Wooting's stock 2.13.1 firmware, as profile 0 uses
 * it: one colour, base brightness 255, not inverted. Each layer keeps a
 * level per LED. A press sets it to TRAIL_PRESSED, the next frame shows it
 * as TRAIL_FULL, and every `speed` ms after takes one off.
 *
 * A level at 99 or more shows the colour. Below that the colour fades into
 * what the layers under it drew, read back from stock's frame buffer, so
 * with its red already white balanced; the result is balanced again on its
 * way to the LEDs.
 */

/* The profile's two layers, over the noise: white, then cyan on top. Colours are RGB565. */
#define TRAIL_WHITE 0xFFFF
#define TRAIL_WHITE_SPEED 8
#define TRAIL_CYAN 0x07FF
#define TRAIL_CYAN_SPEED 4

#define TRAIL_PRESSED 251
#define TRAIL_FULL 250

typedef struct {
    rgb_t    color;
    uint8_t  speed;
    uint16_t carry;
    uint8_t  level[RGB_MATRIX_LED_COUNT];
} trail_t;

static inline void trail_press(trail_t *trail, uint8_t led) {
    trail->level[led] = TRAIL_PRESSED;
}

/* Stock counts whole steps in 8 bits and keeps the rest of the time for the next frame. */
static inline void trail_advance(trail_t *trail, uint16_t elapsed) {
    uint16_t time  = elapsed + trail->carry;
    uint8_t  steps = time / trail->speed;
    trail->carry   = time - steps * trail->speed;
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        uint8_t level = trail->level[i];
        if (level == 0) {
            continue;
        }
        trail->level[i] = steps > level ? 0 : level == TRAIL_PRESSED ? TRAIL_FULL : level - steps;
    }
}

/* LED `led` with the trail drawn over `under`, both colours as they go to the driver. */
static inline rgb_t trail_over(const trail_t *trail, uint8_t led, rgb_t under) {
    uint8_t level = trail->level[led];
    if (level == 0) {
        return under;
    }
    uint8_t strength = level * 255U / TRAIL_FULL;
    if (strength >= 100) {
        return trail->color;
    }
    int32_t keep = (100 - strength) * 255 / 100;
    rgb_t   c    = trail->color;
    return (rgb_t){
        .r = ((stock_rgb_red(under.r) - c.r) * keep + (c.r << 8)) >> 8,
        .g = ((under.g - c.g) * keep + (c.g << 8)) >> 8,
        .b = ((under.b - c.b) * keep + (c.b << 8)) >> 8,
    };
}
