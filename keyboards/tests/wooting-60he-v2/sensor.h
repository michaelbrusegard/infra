#pragma once

#include <math.h>
#include <stdint.h>

#include "hall.h"

/*
 * A Lekker Tikken under the curve hall.c assumes: the field's fraction of the
 * way from rest to bottom-out is the inverse of that curve at the given
 * depth. Tests built on it check calibration, thresholds and Rapid Trigger,
 * not how closely the curve matches real switches.
 */
static double model_frac(double depth_mm) {
    const hall_key_t curve = {.rest = 0, .bottom = HALL_DEPTH_MAX};
    double           want  = depth_mm / 4.0 * HALL_DEPTH_MAX;
    if (want <= 0) return 0;
    if (want >= HALL_DEPTH_MAX) return 1;
    uint16_t lo = 6, hi = HALL_DEPTH_MAX;
    while (hi - lo > 1) {
        uint16_t mid = (uint16_t)((lo + hi) / 2);
        if (hall_depth(&curve, mid) < want) lo = mid;
        else hi = mid;
    }
    double below = hall_depth(&curve, lo), above = hall_depth(&curve, hi);
    return (lo + (above > below ? (want - below) / (above - below) : 0)) / HALL_DEPTH_MAX;
}

typedef struct {
    double rest_field;
    double bottom_field;
    int    polarity;
    double noise;
} sensor_t;

static uint32_t rng_state = 12345;

static double rnd(void) {
    rng_state = rng_state * 1664525u + 1013904223u;
    return (rng_state >> 8) / 16777216.0;
}

static uint16_t sensor_raw(const sensor_t *s, double depth_mm) {
    double field = s->rest_field + model_frac(depth_mm) * (s->bottom_field - s->rest_field);
    long   raw   = lround(2048.0 + s->polarity * field + (rnd() * 2 - 1) * s->noise);
    return (uint16_t)(raw < 0 ? 0 : raw > 4095 ? 4095 : raw);
}

static int failures;

#define CHECK(cond, ...)                                \
    do {                                                \
        if (!(cond)) {                                  \
            failures++;                                 \
            printf("FAIL %s:%d: ", __FILE__, __LINE__); \
            printf(__VA_ARGS__);                        \
            printf("\n");                               \
        }                                               \
    } while (0)
