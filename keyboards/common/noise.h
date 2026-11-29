#pragma once

#include <stdint.h>

#include "color.h"

/*
 * The Noise base effect of the Wooting's stock 2.13.1 firmware, bit for bit:
 * 3D simplex noise in fixed point over the switch matrix, blending two
 * colours.
 *
 * Its inputs are the Wooting's matrix row and column, not LED positions, so
 * the top matrix row, which has no keys, is row 0. The third axis is a phase
 * that starts at 0 when the effect loads and advances by noise_advance()
 * each frame. Stock draws a frame once at least 16 ms have passed since the
 * last one and passes the time actually elapsed.
 */

/* The profile's settings, as Wootility saves them: two RGB565 colours, speed and size. */
#define NOISE_GOLD 0xFF00
#define NOISE_VIOLET 0x781F
#define NOISE_SPEED 50
#define NOISE_SCALE 30

/* Ken Perlin's permutation, as stock uses it. */
static const uint8_t noise_perm[256] = {
    151, 160, 137, 91,  90,  15,  131, 13,  201, 95,  96,  53,  194, 233, 7,   225, 140, 36,  103, 30,  69,  142, 8,   99,  37,  240, 21,  10,  23,  190, 6,   148,
    247, 120, 234, 75,  0,   26,  197, 62,  94,  252, 219, 203, 117, 35,  11,  32,  57,  177, 33,  88,  237, 149, 56,  87,  174, 20,  125, 136, 171, 168, 68,  175,
    74,  165, 71,  134, 139, 48,  27,  166, 77,  146, 158, 231, 83,  111, 229, 122, 60,  211, 133, 230, 220, 105, 92,  41,  55,  46,  245, 40,  244, 102, 143, 54,
    65,  25,  63,  161, 1,   216, 80,  73,  209, 76,  132, 187, 208, 89,  18,  169, 200, 196, 135, 130, 116, 188, 159, 86,  164, 100, 109, 198, 173, 186, 3,   64,
    52,  217, 226, 250, 124, 123, 5,   202, 38,  147, 118, 126, 255, 82,  85,  212, 207, 206, 59,  227, 47,  16,  58,  17,  182, 189, 28,  42,  223, 183, 170, 213,
    119, 248, 152, 2,   44,  154, 163, 70,  221, 153, 101, 155, 167, 43,  172, 9,   129, 22,  39,  253, 19,  98,  108, 110, 79,  113, 224, 232, 178, 185, 112, 104,
    218, 246, 97,  228, 251, 34,  242, 193, 238, 210, 144, 12,  191, 179, 162, 241, 81,  51,  145, 235, 249, 14,  239, 107, 49,  192, 214, 31,  181, 199, 106, 157,
    184, 84,  204, 176, 115, 121, 50,  45,  127, 4,   150, 254, 138, 236, 205, 93,  222, 114, 67,  29,  24,  72,  243, 141, 128, 195, 78,  66,  215, 61,  156, 180,
};

/* The phase after a frame `elapsed` ms after the last one. */
static inline uint32_t noise_advance(uint32_t phase, uint16_t elapsed, uint8_t speed) {
    return phase + (((int32_t)elapsed * speed) >> 5);
}

/* An RGB565 colour widened as stock does: a channel that is not 0 gets its low bits set. */
static inline rgb_t noise_rgb565(uint16_t color) {
    uint8_t r = (color >> 8) & 0xF8, g = (color >> 3) & 0xFC, b = (color << 3) & 0xF8;
    return (rgb_t){.r = r ? r | 7 : 0, .g = g ? g | 3 : 0, .b = b ? b | 7 : 0};
}

/* Stock's blend: `amount` 0 is `from` and 255 is `to`, exactly. */
static inline rgb_t noise_blend(rgb_t from, rgb_t to, uint8_t amount) {
    if (amount == 0) return from;
    if (amount == 255) return to;
    uint16_t rest = 255 - amount;
    return (rgb_t){
        .r = (to.r * amount + from.r * rest) >> 8,
        .g = (to.g * amount + from.g * rest) >> 8,
        .b = (to.b * amount + from.b * rest) >> 8,
    };
}

static inline uint8_t noise_hash(uint32_t i, uint32_t j, uint32_t k) {
    return noise_perm[(uint8_t)(noise_perm[(uint8_t)(noise_perm[(uint8_t)k] + j)] + i)];
}

/* Perlin's gradient for hash `h`, in Q14. */
static inline int32_t noise_grad(uint8_t h, int32_t x, int32_t y, int32_t z) {
    int32_t u = h & 8 ? y : x;
    int32_t v = !(h & 12) ? y : (h & 13) == 12 ? x : z;
    return (h & 1 ? -u : u) + (h & 2 ? -v : v);
}

/* One corner's share: (0.6 - d²)⁴ times its gradient, with 0.6 in Q28. */
static inline int32_t noise_corner(uint8_t h, int32_t x, int32_t y, int32_t z) {
    uint32_t ux = x, uy = y, uz = z;
    int32_t  t  = (int32_t)(0x0999999AU - ux * ux - uy * uy - uz * uz) >> 12;
    if (t <= 0) return 0;
    int32_t t2 = (int32_t)((uint32_t)t * (uint32_t)t) >> 16;
    return ((t2 * t2) >> 16) * noise_grad(h, x, y, z);
}

/* The cell origin minus the unskew, in Q14: i - (i + j + k) / 6. */
static inline uint32_t noise_origin(uint32_t cell, uint64_t unskew) {
    return (uint32_t)((((uint64_t)cell << 32) - unskew) >> 18);
}

/*
 * How far a point `row` and `col` 16ths of a key from the matrix origin is
 * from the first colour, 0, to the second, 255. A noise cell is 4096 units,
 * and `scale` is how many 16ths of one unit a key takes. Stock only asks at
 * whole keys, which noise_amount() does.
 */
static inline uint8_t noise_amount_at(uint32_t phase, uint16_t row, uint16_t col, uint8_t scale) {
    uint32_t x = (uint32_t)row * scale;
    uint32_t y = (uint32_t)col * scale;
    uint32_t z = phase;

    /* Skewed by a third, halved so the sums fit in 32 bits. */
    uint32_t skew = ((uint64_t)z + x + y) * 0x55555554U >> 32;
    uint32_t i    = ((x >> 1) + (skew >> 1)) >> 11;
    uint32_t j    = ((y >> 1) + (skew >> 1)) >> 11;
    uint32_t k    = ((z >> 1) + (skew >> 1)) >> 11;

    uint64_t unskew = ((uint64_t)i + j + k) * 0x2AAAAAACU;
    int32_t  x0     = (x << 2) - noise_origin(i, unskew);
    int32_t  y0     = (y << 2) - noise_origin(j, unskew);
    int32_t  z0     = (z << 2) - noise_origin(k, unskew);

    /* Which of the cell's six simplices holds the point: the corners after the first. */
    uint8_t i1, j1, k1, i2, j2, k2;
    if (x0 >= y0) {
        if (y0 >= z0) {
            i1 = 1, j1 = 0, k1 = 0, i2 = 1, j2 = 1, k2 = 0;
        } else if (x0 >= z0) {
            i1 = 1, j1 = 0, k1 = 0, i2 = 1, j2 = 0, k2 = 1;
        } else {
            i1 = 0, j1 = 0, k1 = 1, i2 = 1, j2 = 0, k2 = 1;
        }
    } else {
        if (y0 < z0) {
            i1 = 0, j1 = 0, k1 = 1, i2 = 0, j2 = 1, k2 = 1;
        } else if (x0 < z0) {
            i1 = 0, j1 = 1, k1 = 0, i2 = 0, j2 = 1, k2 = 1;
        } else {
            i1 = 0, j1 = 1, k1 = 0, i2 = 1, j2 = 1, k2 = 0;
        }
    }

    /* 1/6, 1/3 and 1/2 in Q14. */
    int32_t n = noise_corner(noise_hash(i, j, k), x0, y0, z0);
    n += noise_corner(noise_hash(i + i1, j + j1, k + k1), x0 - i1 * 0x4000 + 0xAAA, y0 - j1 * 0x4000 + 0xAAA, z0 - k1 * 0x4000 + 0xAAA);
    n += noise_corner(noise_hash(i + i2, j + j2, k + k2), x0 - i2 * 0x4000 + 0x1555, y0 - j2 * 0x4000 + 0x1555, z0 - k2 * 0x4000 + 0x1555);
    n += noise_corner(noise_hash(i + 1, j + 1, k + 1), x0 - 0x2000, y0 - 0x2000, z0 - 0x2000);

    return ((uint32_t)(n >> 8) * 0x416C + 0x80000000U) >> 24;
}

/* The key at matrix `row` and `col`, as stock asks. */
static inline uint8_t noise_amount(uint32_t phase, uint8_t row, uint8_t col, uint8_t scale) {
    return noise_amount_at(phase, (uint16_t)(row * 16U), (uint16_t)(col * 16U), scale);
}
