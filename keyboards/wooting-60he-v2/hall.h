#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * Turns 12-bit Hall sensor readings into key travel and key state the way the
 * stock 2.13.1 application does in Tachyon mode, read from its code:
 *
 * - The field is |raw - 2048|, read as 0 within 79 counts of 2048, so both
 *   magnet polarities press the same way.
 * - At boot a key takes HALL_BOOT_SAMPLES readings, as stock's grouped
 *   calibration takes them. Its noise is 1.2 times half their spread, and
 *   its rest their maximum, 5 counts higher for a noise of 4 or less. A
 *   backlash filter as wide as the noise follows the field, and the key
 *   travels once the filtered field is more than 5 counts above rest.
 * - Travel is the filtered field's fraction of the way from rest to the
 *   bottom-out field, 1250 for the Lekker Tikken, through the switch's curve
 *   in lekker_tikken.h. A key that reads more than 240 past its bottom-out
 *   field moves the bottom-out field up to 240 below the reading.
 *   Like stock, a key also estimates its bottom-out field from fast presses
 *   that stop and settle for 15 ms, which can pull it below 1250.
 * - Every key relearns its rest and noise from the mean and spread of 1000
 *   readings, at boot and then at most every 20 s once no key has moved for
 *   5 s. A key that drifts while it learns ends the round for every key.
 *   Stock's main task paces those rounds and the scans just after boot;
 *   hall_learn_scan counts them as one main-task pass per scan, which stock's
 *   real loop rate has not been measured against.
 *
 * Travel is in stock's 12-bit unit: 0 is the top, HALL_DEPTH_MAX bottom-out at
 * 4.0 mm. The profile in hall_config_t is in Wootility's 14-bit unit, where
 * 16383 is 4.0 mm, and converts the way stock does.
 */

#define HALL_DEPTH_MAX 4095U

#define HALL_BOOT_SAMPLES 100U

typedef struct {
    uint16_t actuation;
    uint16_t rt_press;
    uint16_t rt_release;
    bool     rapid_trigger;
    bool     rt_ends_at_actuation;
} hall_config_t;

typedef struct {
    float    mean;
    float    m2;
    float    ema;
    float    spread;
    float    drift;
    uint16_t count;
    uint8_t  checks;
    uint8_t  state;
} hall_stats_t;

/*
 * Stock's bottom-out estimator state (application 0x802644c), one field per
 * field of its key record; the comments give the record offset.
 */
typedef struct {
    float    speed;        /* +44, field counts per ms */
    float    top_speed;    /* +48 */
    float    settle_mean;  /* +72 */
    uint16_t low;          /* +16 */
    uint16_t estimate;     /* +18 */
    uint16_t peak;         /* +22 */
    uint16_t floor;        /* +24 */
    uint16_t hold;         /* +28 */
    uint16_t hold_max;     /* +30 */
    uint16_t trust;        /* +34 */
    uint16_t confidence;   /* +36 */
    uint16_t gain;         /* +38 */
    uint16_t settled_max;  /* +40 */
    uint16_t stroke_us;    /* +54 */
    uint16_t last_us;      /* +56 */
    uint16_t last_field;   /* +58 */
    uint16_t settle_us;    /* +64 */
    uint16_t settle_start; /* +66 */
    uint16_t settle_max;   /* +68 */
    uint16_t settle_min;   /* +70 */
    uint16_t settle_count; /* +76 */
    uint8_t  type;         /* +20 */
    uint8_t  have_peak;    /* +21 */
    uint8_t  weight;       /* +26 */
    uint8_t  hold_count;   /* +32 */
    uint8_t  hold_miss;    /* +33 */
    uint8_t  slow_count;   /* +52 */
    uint8_t  stroke;       /* +53 */
    uint8_t  settling;     /* +60 */
    uint8_t  learned;      /* +80 */
} hall_bottom_t;

typedef struct {
    uint16_t     rest;
    uint16_t     noise;
    uint16_t     filtered;
    uint16_t     bottom;
    uint16_t     depth;
    uint16_t     extreme;
    uint16_t     field;
    uint16_t     previous;
    uint16_t     boot_min;
    uint16_t     boot_max;
    uint8_t      boot_count;
    uint8_t      quiet;
    bool         calibrated;
    bool         pressed;
    bool         rt_session;
    bool         learning;
    bool         moved;
    bool         sampled;
    hall_stats_t stats;
    hall_bottom_t bo;
} hall_key_t;

/* The board-wide schedule of stock's rest relearning. Zero it at boot. */
typedef struct {
    uint32_t moved_ms;
    uint32_t round_ms;
    uint8_t  settling;
    uint8_t  group;
    bool     booted;
    bool     moving;
    bool     resting;
    bool     learning;
} hall_learn_t;

#define HALL_ZERO_FIELD 2048U
#define HALL_ZERO_WINDOW 79U
#define HALL_TRAVEL_MARGIN 5U

void hall_key_reset(hall_key_t *key);

/* Drops the key's press and Rapid Trigger state but keeps its calibration. */
void hall_key_release(hall_key_t *key);

static inline uint16_t hall_field(uint16_t raw) {
    uint16_t field = (uint16_t)(raw > HALL_ZERO_FIELD ? raw - HALL_ZERO_FIELD : HALL_ZERO_FIELD - raw);
    return field <= HALL_ZERO_WINDOW ? 0 : field;
}

uint16_t hall_depth(const hall_key_t *key, uint16_t filtered);

/*
 * Feeds one reading and returns whether the key is pressed. now_us is when
 * the reading was taken, from a free-running 1 MHz count, as stock's TIM2;
 * only differences between readings matter, modulo 65536. A key reads as
 * released until its boot calibration has HALL_BOOT_SAMPLES readings.
 */
bool hall_key_update(hall_key_t *key, const hall_config_t *config, uint16_t raw, uint16_t now_us);

/* Whether the filtered field is past rest, stock's test for a key in use. */
static inline bool hall_key_active(const hall_key_t *key) {
    return key->calibrated && key->filtered > key->rest + HALL_TRAVEL_MARGIN;
}

/* The parts of hall_key_sample and hall_key_travel below that are not inline. */
void hall_key_boot_sample(hall_key_t *key, uint16_t field);
bool hall_key_travel_slow(hall_key_t *key, const hall_config_t *config, uint16_t now_us);

/*
 * hall_key_update in stock's two halves, for a scanner that selects the next
 * input in between as stock's ADC handler does. hall_key_sample takes the
 * reading through boot calibration and the backlash filter and returns
 * whether the key is past rest + 5; hall_key_travel does the rest for that
 * reading. Call them in pairs.
 *
 * Both are inline for the scan interrupt, which runs them for every key of
 * every scan. A key at rest with nothing to learn or wait out, most of
 * those, needs nothing more from hall_key_travel than what it does here:
 * neither its filtered field nor the one before is past rest.
 */
static inline bool hall_key_sample(hall_key_t *key, uint16_t raw) {
    uint16_t field = hall_field(raw);
    key->sampled   = key->calibrated;
    if (!key->calibrated) {
        hall_key_boot_sample(key, field);
        return false;
    }
    int32_t gap   = (int32_t)field - key->filtered;
    key->field    = field;
    key->previous = key->filtered;
    if (gap > key->noise) {
        key->filtered = (uint16_t)(field - key->noise);
    } else if (gap < -(int32_t)key->noise) {
        key->filtered = (uint16_t)(field + key->noise);
    }
    return hall_key_active(key);
}

static inline bool hall_key_travel(hall_key_t *key, const hall_config_t *config, uint16_t now_us) {
    uint16_t rest_travel = (uint16_t)(key->rest + HALL_TRAVEL_MARGIN);
    if (key->sampled && key->quiet == 0 && !key->learning && key->filtered <= rest_travel && key->previous <= rest_travel) {
        key->sampled = false;
        return key->pressed;
    }
    return hall_key_travel_slow(key, config, now_us);
}

/* Runs the relearning schedule once per scan, after every key's update. */
void hall_learn_scan(hall_learn_t *learn, hall_key_t *keys, uint8_t count, uint32_t now_ms);

/*
 * Rappy Snappy between two keys whose Rapid Trigger reads pressed. The deeper
 * one counts once it leads by more than 159, about 0.16 mm. Within that the
 * last decision stands, so two keys that start level both stay off, and past
 * 4013 on both, both count.
 *
 * hall_snappy_lead sorts two depths into those cases, and hall_rappy_snappy
 * applies one to the two keys. *state keeps the last decision; zero it at
 * boot. The same lead and keys always give the same answer, so a caller can
 * skip scans that change neither.
 */
enum { HALL_SNAPPY_LEVEL, HALL_SNAPPY_A, HALL_SNAPPY_B, HALL_SNAPPY_BOTH };

uint8_t hall_snappy_lead(uint16_t a_depth, uint16_t b_depth);
void    hall_rappy_snappy(bool *a_on, bool *b_on, uint8_t lead, uint8_t *state);
