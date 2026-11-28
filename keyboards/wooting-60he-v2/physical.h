#pragma once

#include <stdbool.h>

#include "matrix.h"

/*
 * The keys as their switches have them, before Rappy Snappy chooses between
 * A and D. Stock lights trails and counts input from these, so a key it does
 * not report still does both, and a key it hands over without a release does
 * neither again. Call from the main loop.
 */

/* Whether any key is past its actuation point. */
bool wooting_physical_down(void);

/* Adds every key that has gone down since the last call to `presses`. */
void wooting_physical_presses(matrix_row_t presses[MATRIX_ROWS]);
