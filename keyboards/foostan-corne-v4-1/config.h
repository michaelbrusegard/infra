#pragma once

#include "split_lighting_config.h"

/*
 * Where the noise sees the Corne: QMK's LED points span 13 keys across and,
 * at 17 points a key, 60 16ths of a key down, and the top row stands for the
 * Wooting's Q row.
 */
#define LIGHTING_WIDTH (13 * 16)
#define LIGHTING_HEIGHT 60
#define LIGHTING_TOP_ROW 2

/* The key left of A, which lights white while the host has Caps Lock on, as the Wooting's Caps key does. */
#define LIGHTING_CAPS_ROW 1
#define LIGHTING_CAPS_COL 0
