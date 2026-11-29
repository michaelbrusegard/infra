#pragma once

#include <stdint.h>

/*
 * How the Wooting's stock 2.13.1 application turns a colour into PWM. A
 * colour goes into its frame buffer white balanced, red at 29/32, and each
 * channel of that is sent through the gamma curve below, scaled by the curve
 * at the brightness level. Every board sends its LEDs that PWM through
 * lighting_pwm(), scaled down to LIGHTING_POWER_LIMIT.
 */

static const uint8_t stock_rgb_gamma[256] = {
    0,   0,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,
    2,   2,   3,   3,   3,   3,   3,   3,   3,   4,   4,   4,   4,   4,   5,   5,
    5,   5,   6,   6,   6,   6,   7,   7,   7,   7,   8,   8,   8,   9,   9,   9,
    10,  10,  10,  10,  10,  10,  11,  11,  11,  11,  11,  11,  12,  12,  13,  13,
    13,  13,  14,  14,  15,  15,  16,  16,  17,  17,  18,  18,  18,  18,  19,  19,
    20,  20,  21,  21,  22,  22,  22,  22,  23,  24,  24,  25,  25,  26,  26,  26,
    27,  27,  28,  29,  29,  30,  31,  32,  32,  33,  34,  35,  35,  36,  37,  38,
    39,  39,  40,  41,  42,  42,  43,  43,  44,  44,  45,  45,  46,  47,  48,  49,
    50,  50,  51,  51,  52,  52,  53,  54,  54,  55,  55,  56,  56,  57,  57,  58,
    58,  59,  59,  60,  60,  61,  61,  62,  62,  63,  64,  65,  66,  67,  68,  69,
    70,  71,  72,  73,  74,  75,  77,  78,  79,  81,  82,  83,  85,  86,  87,  89,
    90,  92,  93,  95,  96,  98,  99,  101, 102, 104, 105, 107, 109, 110, 112, 114,
    115, 117, 119, 120, 122, 124, 126, 127, 129, 131, 133, 135, 137, 138, 140, 142,
    144, 146, 148, 150, 152, 154, 156, 158, 160, 162, 164, 167, 169, 171, 173, 175,
    177, 180, 182, 184, 186, 189, 191, 193, 196, 198, 200, 203, 205, 208, 210, 213,
    215, 218, 220, 223, 225, 228, 231, 233, 236, 239, 241, 244, 247, 249, 252, 255,
};

/* The frame buffer's red for a colour's red. Green and blue go in as they are. */
static inline uint8_t stock_rgb_red(uint8_t red) {
    return ((red + 1U) * 29U) >> 5;
}

/* The PWM for a frame buffer channel at brightness `level`, 255 being full. */
static inline uint8_t stock_rgb_pwm(uint8_t value, uint8_t level) {
    uint8_t scale = stock_rgb_gamma[level];
    return (stock_rgb_gamma[value] * scale + scale) >> 8;
}

/*
 * The most PWM any LED channel gets, out of 255, which keeps the current the
 * LEDs draw from USB in check. Each board sets its own in its config.h, which
 * QMK includes in every source, the LED driver's too.
 */
#ifndef LIGHTING_POWER_LIMIT
#    error "the board's config.h has to set LIGHTING_POWER_LIMIT"
#endif

/*
 * The PWM for a colour at brightness `level`, as red, green and blue: stock's,
 * scaled to LIGHTING_POWER_LIMIT after the gamma curve, so brightness and
 * idle fades still go through the curve as stock's do.
 */
static inline void lighting_pwm(uint8_t pwm[3], uint8_t red, uint8_t green, uint8_t blue, uint8_t level) {
    const uint8_t values[3] = {stock_rgb_red(red), green, blue};
    for (uint8_t i = 0; i < 3; i++) {
        pwm[i] = stock_rgb_pwm(values[i], level) * LIGHTING_POWER_LIMIT / 255U;
    }
}
