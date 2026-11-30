#pragma once

/*
 * Lighting: profile 0 of the stock firmware, from lighting.c and
 * wooting_lighting.c. EEPROM is transient, so these defaults load at every
 * boot; the RM_* keycodes change brightness and the noise's speed until then.
 */
#define RGB_MATRIX_DEFAULT_MODE RGB_MATRIX_CUSTOM_NOISE_TRAILS
/* The noise's speed in the profile, NOISE_SPEED. */
#define RGB_MATRIX_DEFAULT_SPD 50

/* The most PWM any LED channel gets, out of 255, as stock_rgb.h describes. */
#define LIGHTING_POWER_LIMIT 220

/* The host's music shows as a spectrum, as music.h describes, through the gaming interface. */
#define LIGHTING_MUSIC

/* The effect dims and turns the lights off itself, so there is no RGB_MATRIX_TIMEOUT. */
#define RGB_MATRIX_SLEEP

/* The key the profile binds to Caps Lock, which lights white while the host has it on. */
#define LIGHTING_CAPS_ROW 3
#define LIGHTING_CAPS_COL 0

/* Every key's Hall profile as Wootility saved it in slot 0, in its 14-bit unit, where 16383 is 4.0 mm. */
#define HALL_ACTUATION 1606  /* 0.39 mm */
#define HALL_RT_PRESS 835    /* 0.20 mm */
#define HALL_RT_RELEASE 2249 /* 0.55 mm */
#define HALL_RAPID_TRIGGER true
#define HALL_RT_ENDS_AT_ACTUATION true

/*
 * Rappy Snappy between A (3,1) and D (3,3): only the deeper one counts, and
 * both once both are bottomed out, as the profile's SOCD setting "both". It
 * only applies in the host's gaming mode, so outside games both keys register
 * on their own, as home row modifiers need.
 */
#define HALL_SNAPPY_A_ROW 3
#define HALL_SNAPPY_A_COL 1
#define HALL_SNAPPY_B_ROW 3
#define HALL_SNAPPY_B_COL 3
