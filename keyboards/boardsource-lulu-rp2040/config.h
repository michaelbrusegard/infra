#pragma once

#include "split_lighting_config.h"

#define EE_HANDS

/*
 * Bootmagic is the top outer key of each half: = on the left at (0,0), which
 * is QMK's default, and - on the right at (5,0). Without these QMK reads
 * (0,0) on the right half too, which is the left half's key.
 */
#define BOOTMAGIC_ROW_RIGHT 5
#define BOOTMAGIC_COLUMN_RIGHT 0

/*
 * Where the noise sees the Lulu: QMK's LED points span 13 keys across and 4
 * down, and the number row stands for the Wooting's number row.
 */
#define LIGHTING_WIDTH (13 * 16)
#define LIGHTING_HEIGHT (4 * 16)
#define LIGHTING_TOP_ROW 1

/* The key left of A, which lights white while the host has Caps Lock on, as the Wooting's Caps key does. */
#define LIGHTING_CAPS_ROW 2
#define LIGHTING_CAPS_COL 0
