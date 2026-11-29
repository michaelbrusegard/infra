#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * The Wooting's stock 2.13.1 idle dimming, with profile 0's settings:
 * dim after 5 minutes without input, off after 10. Its minutes count 61 s.
 * Each change fades a brightness factor, which scales the brightness level
 * before the driver's gamma curve: to 127 over 2 s when dimming, to 0 over
 * 3 s when turning off, and back to 255 over half a second on input.
 * A fade's first step counts from when it started, not from the last frame.
 * Once the lights are off and the fade is done, stock stops drawing until
 * input brings them back.
 */

#define DIM_MINUTE_MS 61000U
#define DIM_AFTER_MINUTES 5
#define DIM_OFF_AFTER_MINUTES 10

typedef struct {
    uint8_t  level, from, to;
    uint16_t duration, elapsed;
    bool     dimmed, off, fading;
    uint32_t idle;
} dim_t;

static inline void dim_fade(dim_t *dim, uint8_t from, uint8_t to, uint16_t duration) {
    dim->from     = from;
    dim->to       = to;
    dim->duration = duration;
    dim->elapsed  = 0;
}

/* A fade that has run past its duration ends at its target; one that has just reached it is not there yet. */
static inline void dim_step(dim_t *dim, uint16_t elapsed) {
    if (dim->duration == 0) {
        return;
    }
    uint16_t time = dim->elapsed + elapsed;
    if (time > dim->duration) {
        dim->level    = dim->to;
        dim->duration = 0;
        return;
    }
    dim->elapsed     = time;
    uint8_t progress = (uint32_t)time * 255 / dim->duration;
    dim->level       = ((dim->from << 8) + progress * (dim->to - dim->from)) >> 8;
}

static inline void dim_init(dim_t *dim, uint32_t idle) {
    *dim = (dim_t){.level = 255, .idle = idle};
}

/*
 * Moves on to a frame `elapsed` ms after the last one, with no input for
 * `idle` ms, and returns the brightness factor. Idle time going down is input.
 */
static inline uint8_t dim_advance(dim_t *dim, uint32_t idle, uint16_t elapsed) {
    uint32_t minutes = idle / DIM_MINUTE_MS;
    if (idle < dim->idle && (dim->dimmed || dim->off)) {
        dim_fade(dim, dim->off ? 0 : 127, 255, 500);
        dim->dimmed = dim->off = false;
        elapsed               = idle < elapsed ? idle : elapsed;
    } else if (minutes >= DIM_OFF_AFTER_MINUTES && !dim->off) {
        dim_fade(dim, DIM_AFTER_MINUTES == DIM_OFF_AFTER_MINUTES ? 255 : 127, 0, 3000);
        dim->off = true;
        elapsed  = 0;
    } else if (minutes >= DIM_AFTER_MINUTES && minutes < DIM_OFF_AFTER_MINUTES && !dim->dimmed) {
        dim_fade(dim, 255, 127, 2000);
        dim->dimmed = true;
        elapsed     = 0;
    }
    dim->idle   = idle;
    dim->fading = dim->duration != 0;
    dim_step(dim, elapsed);
    return dim->level;
}

static inline bool dim_paused(const dim_t *dim) {
    return dim->off && !dim->fading;
}
