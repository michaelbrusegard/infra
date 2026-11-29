#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * The power-on reveal: after a cold start the LEDs come on one at a time, in
 * a scattered order that is the same on every board half and every boot,
 * one every REVEAL_STEP_MS, until all show the lighting. Times are
 * milliseconds from a free-running 32-bit count, so they may wrap.
 */

#define REVEAL_STEP_MS 32U

typedef enum {
    REVEAL_COLD,
    REVEAL_WAITING,
    REVEAL_RUNNING,
    REVEAL_DONE,
} reveal_state_t;

typedef struct {
    reveal_state_t state;
    uint8_t        count;
    uint32_t       at;
    uint8_t        rank[RGB_MATRIX_LED_COUNT];
} reveal_t;

/* A Fisher-Yates shuffle driven by xorshift32 from a fixed seed. */
static inline void reveal_init(reveal_t *reveal, uint8_t count) {
    uint8_t  order[RGB_MATRIX_LED_COUNT];
    uint32_t x = 0x9E3779B9U;
    for (uint8_t i = 0; i < count; i++) {
        order[i] = i;
    }
    for (uint8_t i = count; i > 1; i--) {
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        uint8_t j = x % i, swap = order[i - 1];
        order[i - 1] = order[j];
        order[j]     = swap;
    }
    for (uint8_t i = 0; i < count; i++) {
        reveal->rank[order[i]] = i;
    }
    reveal->count = count;
}

static inline uint32_t reveal_duration(const reveal_t *reveal) {
    return (uint32_t)reveal->count * REVEAL_STEP_MS;
}

/* Runs the reveal as if it had started `elapsed` ms before `now`. */
static inline void reveal_from(reveal_t *reveal, uint32_t elapsed, uint32_t now) {
    if (elapsed >= reveal_duration(reveal)) {
        reveal->state = REVEAL_DONE;
        return;
    }
    reveal->state = REVEAL_RUNNING;
    reveal->at    = now - elapsed;
}

static inline void reveal_advance(reveal_t *reveal, uint32_t now) {
    if (reveal->state == REVEAL_RUNNING && now - reveal->at >= reveal_duration(reveal)) {
        reveal->state = REVEAL_DONE;
    }
}

/* The first LED comes on one step in, and the last as the reveal ends. */
static inline bool reveal_shown(const reveal_t *reveal, uint8_t led, uint32_t now) {
    switch (reveal->state) {
        case REVEAL_DONE:
            return true;
        case REVEAL_RUNNING:
            return now - reveal->at >= (reveal->rank[led] + 1U) * REVEAL_STEP_MS;
        default:
            return false;
    }
}
