#pragma once

#include <stdbool.h>

#include "action_layer.h"
#include "color.h"
#include "fn_palette.h"
#include "layers.h"

/*
 * The Fn layer's lighting as the stock 2.13.1 firmware shows profile 0's Fn
 * RGB layer.
 *
 * While the layer is on, stock draws every key from this table and nothing
 * else: no base effect, no trails. A key the layer gives no colour is black,
 * not the effect. The switch is instant both ways, on the next frame.
 *
 * Stock does not move the effects on while the layer is on, but it keeps
 * their clock: the first frame after the layer goes off passes them the whole
 * time it was on, except time spent fading the brightness, which it drops.
 * Presses while the layer is on are still recorded, so a key pressed then
 * starts its trail at the release, unless that first step puts it out.
 *
 * These colours go through the same brightness as the effects' colours: stock
 * applies brightness after both, when it sends the frame.
 */

/* Stock counts the Fn keys as one, so the layer is on while either is held. */
static inline bool fn_lighting_shown(void) {
    return layer_state_is(_FN);
}

/*
 * By matrix row and column, which is how stock stores the layer. Positions
 * with no key are as stock has them and never shown. The split space bar is
 * columns 4, 6 and 8 of the bottom row.
 */
static const rgb_t fn_lighting[MATRIX_ROWS][MATRIX_COLS] = {
    {FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF},
    {FN_PINK, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_VIOLET, FN_PINK},
    {FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF},
    {FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_BLUE, FN_BLUE, FN_BLUE, FN_BLUE, FN_OFF, FN_OFF, FN_OFF, FN_OFF},
    {FN_DARK_GREY, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_OFF, FN_GREY},
    {FN_GREY, FN_DARK_GREY, FN_DARK_GREY, FN_GREY, FN_DARK_GREY, FN_GREY, FN_GREY, FN_GREY, FN_GREY, FN_GREY, FN_GREY, FN_GREY, FN_GREY, FN_DARK_GREY},
};
