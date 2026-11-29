#include <math.h>

#include "hall.h"
#include "lekker_tikken.h"


/* A filtered field HALL_TRAVEL_MARGIN above rest is travel; another 20 is a key in use. */
#define TRAVEL_MARGIN HALL_TRAVEL_MARGIN
#define MOVING_MARGIN 20U

/* Stock's grouped calibration raises the rest of a key this quiet by this much. */
#define QUIET_NOISE 4U
#define QUIET_REST_MARGIN 5U

/* Stock nominal bottom-out field of the Lekker Tikken, the least span from rest, and the overshoot that moves it. */
#define TIKKEN_BOTTOM 1250U
#define MIN_SPAN 50U
#define BOTTOM_OVERSHOOT 240U

/* The Lekker Tikken's weight in stock's switch table, the estimator's starting trust in itself. */
#define BOTTOM_WEIGHT 70U

/* Stock's least actuation for the Lekker Tikken, 8190 / 70, and its release hysteresis without Rapid Trigger. */
#define MIN_ACTUATION 117U
#define RELEASE_HYSTERESIS 96U
#define LOW_RELEASE 16U
#define LOW_ACTUATION 112U

/* Rapid Trigger follows a peak or trough only once travel passes it by this much. */
#define RT_FOLLOW 32

#define LEARN_SAMPLES 1000U
#define LEARN_SETTLE 25U
#define LEARN_CHECK_FROM 400U
#define LEARN_CHECK_EVERY 100U
#define LEARN_CHECKS 9U
#define LEARN_MAX_EMA_GAP 4.0f
#define LEARN_MAX_DRIFT 0.5f
#define IDLE_MS 4999U
#define ROUND_MS 19999U

/*
 * After its boot calibration stock lets one scan through, then holds travel
 * for four while its main task settles, and learns from the fifth. Counted in
 * scans, as one main-task pass per scan.
 */
#define QUIET_SCANS 4U
#define SETTLE_SCANS 4U

enum { STATS_IDLE, STATS_RUNNING, STATS_DONE, STATS_MOVED };


static uint16_t to_12bit(uint32_t wootility) {
    return (uint16_t)((wootility & 0x3FFFU) * HALL_DEPTH_MAX / 16383U);
}

void hall_key_reset(hall_key_t *key) {
    *key = (hall_key_t){0};
}

void hall_key_release(hall_key_t *key) {
    key->pressed    = false;
    key->rt_session = false;
    key->depth      = 0;
}

uint16_t hall_depth(const hall_key_t *key, uint16_t filtered) {
    if (filtered <= key->rest + TRAVEL_MARGIN) {
        return 0;
    }
    uint32_t position = HALL_DEPTH_MAX;
    if (key->bottom > key->rest) {
        position = (uint32_t)(filtered - key->rest) * HALL_DEPTH_MAX / (uint32_t)(key->bottom - key->rest);
        if (position > HALL_DEPTH_MAX) {
            position = HALL_DEPTH_MAX;
        }
    }
    uint32_t index    = position >> 5;
    uint32_t low      = tikken_knots[index];
    uint32_t offset   = position & 31U;
    uint32_t span     = index == 127 ? 31U : 32U;
    uint32_t line     = low + ((tikken_knots[index + 1] - low) * offset + span / 2) / span;
    uint32_t rounding = tikken_rounding[position >> 4] >> ((position & 15U) * 2) & 3U;
    return (uint16_t)(line + rounding - 1U);
}

/* Stock's own order: the minimum only moves on a reading that does not raise the maximum. */
void hall_key_boot_sample(hall_key_t *key, uint16_t field) {
    if (key->boot_count == 0) {
        key->boot_min = UINT16_MAX;
        key->boot_max = 0;
    }
    if (field > key->boot_max) {
        key->boot_max = field;
    } else if (field < key->boot_min) {
        key->boot_min = field;
    }
    if (++key->boot_count < HALL_BOOT_SAMPLES) {
        return;
    }
    float half      = ceilf(((float)key->boot_max - (float)key->boot_min) * 0.5f);
    key->noise      = (uint16_t)(half * 0x1.333334p+0f);
    key->rest       = (uint16_t)(key->boot_max + (key->noise <= QUIET_NOISE ? QUIET_REST_MARGIN : 0));
    /*
     * Stock's span check, wrapping as its unsigned arithmetic does past the
     * nominal field. Stock measures it from the rest of the bank by bank
     * calibration it runs first; the grouped maximum stands in for that.
     */
    uint32_t span   = (uint32_t)(TIKKEN_BOTTOM - key->boot_max) * HALL_DEPTH_MAX;
    key->bottom     = (uint16_t)(key->boot_max + (span <= MIN_SPAN * HALL_DEPTH_MAX + 4094U ? MIN_SPAN : span / HALL_DEPTH_MAX));
    key->bo         = (hall_bottom_t){.low = 4095, .estimate = 4095, .floor = 4095};
    key->quiet      = QUIET_SCANS + 1U;
    key->filtered   = 0;
    key->calibrated = true;
}

/* Welford's mean and spread, with stock's drift checks, in stock's float steps. */
static uint8_t learn_sample(hall_stats_t *s, uint16_t field) {
    if (s->state != STATS_RUNNING) {
        return s->state;
    }
    float x     = (float)field;
    float delta = x - s->mean;
    s->count++;
    s->mean = delta / (float)s->count + s->mean;
    s->m2   = fmaf(delta, x - s->mean, s->m2);
    if (s->count == 1) {
        s->ema = x;
        return s->state;
    }
    s->ema = fmaf(x, 0x1.9999ap-5f, s->ema * 0x1.e66666p-1f);
    if (s->count > LEARN_SETTLE) {
        if (fabsf(s->ema - s->mean) > LEARN_MAX_EMA_GAP) {
            return s->state = STATS_MOVED;
        }
        if (s->count > LEARN_CHECK_FROM && s->count > LEARN_CHECK_FROM + LEARN_CHECK_EVERY * (s->checks + 1U) && s->checks <= LEARN_CHECKS) {
            float spread = sqrtf(s->m2 / (float)(s->count - 1));
            if (s->checks > 0) {
                s->drift = spread - s->spread + s->drift;
                if (fabsf(s->drift) > LEARN_MAX_DRIFT) {
                    return s->state = STATS_MOVED;
                }
            }
            s->spread = spread;
            s->checks++;
        }
    }
    if (s->count >= LEARN_SAMPLES) {
        s->state = STATS_DONE;
    }
    return s->state;
}

static void learn_finish(hall_key_t *key) {
    const hall_stats_t *s      = &key->stats;
    double              spread = 0;
    if (s->count > 1) {
        spread = (double)(float)((double)sqrtf(s->m2 / (float)(s->count - 1)) * 0x1.6666666666666p+1) * 0x1.ccccccccccccdp-1;
    }
    float noise    = (float)((double)(float)key->noise * 0x1.9999999999998p-4 + spread);
    key->noise     = (uint16_t)ceilf(noise);
    key->rest      = (uint16_t)((uint32_t)ceilf(s->mean) + 2U);
    key->learning  = false;
}

/*
 * Stock's bottom-out estimator, application 0x802644c. It times the filtered
 * field's speed, waits for a press faster than the bottom-out field / 22 +
 * 6.5 counts per ms to slow below 2 for three readings, then for the field
 * to hold within 5 per ms and 2 of its mean for 15 ms. Each such hold refines
 * the estimate it reports in bo->estimate. The arithmetic, its order and its
 * 8- and 16-bit truncations are stock's, at the Lekker Tikken's weight.
 */
#define DIV255(x) ((uint32_t)(x) / 255U)
#define SDIV255(x) ((int32_t)(x) / 255)

static uint16_t add_capped(uint32_t value, uint32_t add, uint32_t cap) {
    return (int32_t)value > (int32_t)(cap - add) ? (uint16_t)cap : (uint16_t)(value + add);
}

/* How far below a held level stock puts its floor for the estimate. */
static uint32_t floor_margin(uint32_t level) {
    uint32_t over = (level < 350U ? 350U : level) - 350U;
    return DIV255(BOTTOM_WEIGHT * DIV255((uint16_t)over * 42U));
}

static void report_bottom(hall_bottom_t *b, uint32_t estimate, uint32_t doubt, uint32_t weight) {
    b->weight     = (uint8_t)weight;
    uint32_t sure = (uint16_t)(b->trust + DIV255(doubt * 127U));
    b->confidence = (uint16_t)(sure >= 2000U ? 2000U : sure);
    if (estimate > 500U) {
        uint32_t lean = BOTTOM_WEIGHT * (estimate > 1499U ? 255U : (estimate - 500U) * 255U / 1000U);
        estimate      = (uint16_t)(estimate - DIV255(DIV255(lean) * 10U));
    }
    b->estimate = (uint16_t)estimate;
}

/* Splits the weight between the estimate and the peak by where the held level sits between them. */
static void blend_bottom(hall_bottom_t *b, uint32_t level, uint32_t estimate) {
    uint32_t peak  = b->peak;
    uint32_t share = peak == estimate ? 0 : (uint8_t)((level - estimate) * 255U / (peak - estimate));
    uint32_t part  = DIV255(BOTTOM_WEIGHT * share);
    report_bottom(b, estimate, (uint16_t)(BOTTOM_WEIGHT - part), part & 0xFFU);
}

/* Places the estimate between the floor and the reference by how much the held level gives. */
static void scale_bottom(hall_bottom_t *b, uint32_t level, uint32_t reference, uint32_t margin, bool peaked) {
    uint32_t give = (uint16_t)(level - reference + margin);
    uint32_t low  = DIV255(margin * 127U);
    uint32_t high = DIV255(margin * 229U);
    uint32_t pull;
    if (give <= (low & 0xFFFFU)) {
        pull = b->gain;
    } else if (give >= (high & 0xFFFFU)) {
        pull = 0;
    } else {
        pull = (uint16_t)(b->gain - b->gain * (give - low) / (high - low));
    }
    if (give <= (low & 0xFFFFU) || give < (high & 0xFFFFU)) {
        if (pull <= 500U) {
            pull = 0;
        } else if (pull >= 1000U) {
            pull = 255;
        } else {
            uint32_t s = (pull - 500U) * 255U / 500U;
            pull       = DIV255(s * s);
        }
    }
    uint32_t estimate = (uint16_t)(b->floor + DIV255(give * pull));
    if (peaked) {
        blend_bottom(b, level, estimate);
    } else {
        report_bottom(b, estimate, 0, BOTTOM_WEIGHT);
    }
}

static void refine_bottom(hall_bottom_t *b, uint32_t level) {
    uint32_t margin = floor_margin(b->peak);
    b->floor        = (uint16_t)(b->peak - margin);
    if (level > b->floor) {
        scale_bottom(b, level, b->peak, margin, true);
    } else {
        blend_bottom(b, level, level);
    }
}

static void place_bottom(hall_bottom_t *b, uint32_t level) {
    if (b->have_peak) {
        refine_bottom(b, level);
        return;
    }
    uint32_t margin = floor_margin(level);
    b->floor        = (uint16_t)(level - margin);
    if (level > b->floor) {
        scale_bottom(b, level, level, margin, false);
    } else {
        report_bottom(b, level, 0, BOTTOM_WEIGHT);
    }
}

/* Holds that keep coming back above the reference raise the peak. */
static void track_holds(hall_bottom_t *b, uint32_t level, uint32_t settled) {
    uint32_t reference = b->have_peak ? b->peak : level;
    uint32_t keep, top;
    if (b->hold_count != 0 && settled < b->hold) {
        uint32_t slack = DIV255(BOTTOM_WEIGHT * DIV255(b->hold * 29U));
        if ((int32_t)(b->hold - settled) > (int32_t)slack && ++b->hold_miss == 3U) {
            b->hold_miss = 0;
            if (--b->hold_count == 0) {
                b->hold     = 0;
                b->hold_max = 0;
            }
        }
        place_bottom(b, level);
        return;
    }
    if (b->hold_count != 0) {
        keep = b->hold;
        top  = b->hold_max;
    } else if (settled > reference) {
        keep        = settled;
        top         = 0;
        b->hold     = (uint16_t)settled;
        b->hold_max = 0;
    } else {
        place_bottom(b, level);
        return;
    }
    uint8_t count = (uint8_t)(b->hold_count + 1U);
    if (settled > top) {
        b->hold_max = (uint16_t)settled;
        top         = settled;
    }
    b->hold_miss = 0;
    /* hold_count stays at 3 or less, but count * count = 0 is stock's UDIV by zero, which gives 0. */
    uint32_t square = (uint32_t)count * count;
    uint32_t raised = (uint16_t)(top - (square ? DIV255(top * 5U) / square : 0));
    b->hold_count   = count;
    if (reference < raised) {
        b->peak      = (uint16_t)raised;
        b->have_peak = 1;
        if (raised > keep) {
            b->hold       = (uint16_t)top;
            b->hold_count = 1;
            refine_bottom(b, level);
            return;
        }
    }
    if (count == 3U) {
        b->peak       = (uint16_t)keep;
        b->have_peak  = 1;
        b->hold       = top > keep ? (uint16_t)top : 0;
        b->hold_max   = top > keep ? b->hold_max : 0;
        b->hold_count = top > keep ? 1 : 0;
        refine_bottom(b, level);
        return;
    }
    place_bottom(b, level);
}

/* A hold of 15 ms: credit or debit the trust, then the gain, then place the estimate. */
static void bottom_settled(hall_key_t *key) {
    hall_bottom_t *b       = &key->bo;
    uint32_t       settled = b->settle_min;
    uint32_t       low     = b->low;
    uint32_t       level   = low;
    uint32_t       drop    = 0;
    b->settling            = 0;
    b->stroke              = 0;
    if (low > settled) {
        uint32_t cost = (uint16_t)(DIV255(b->weight * 90U) + 60U);
        b->trust      = b->trust >= cost ? (uint16_t)(b->trust - cost) : 0;
        if (b->settled_max < settled) {
            b->settled_max = (uint16_t)settled;
        }
        if (low == 4095U) {
            if (settled < ((uint32_t)key->rest + key->bottom) >> 1) {
                return;
            }
        } else {
            uint32_t limit = (uint16_t)(low * 123U / 125U - 6U);
            if (limit >= b->floor) {
                limit = b->floor;
            }
            if (settled < limit) {
                track_holds(b, low, settled);
                return;
            }
            if (!b->have_peak) {
                b->peak      = (uint16_t)low;
                b->have_peak = 1;
            }
        }
        drop     = (uint16_t)(low - settled);
        b->low   = (uint16_t)settled;
        b->trust = add_capped(b->trust, (uint16_t)(SDIV255(-60 * (int32_t)b->weight) + 100), 2000U);
        level    = settled;
    } else {
        b->trust = add_capped(b->trust, (uint16_t)(SDIV255(-12 * (int32_t)b->weight) + 20), 2000U);
        if (b->settled_max < settled) {
            b->settled_max = (uint16_t)settled;
        }
    }
    if (level == 4095U) {
        return;
    }
    if (low != 4095U) {
        if (drop == 0) {
            if ((int32_t)settled <= (int32_t)(level + (uint16_t)(BOTTOM_WEIGHT * 30U / 255U + 25U))) {
                b->gain = b->gain >= 2976U ? 3000U : (uint16_t)(b->gain + 25U);
            }
        } else {
            b->gain = add_capped(b->gain, (uint16_t)((drop < 100U ? drop : 100U) + 110U), 3000U);
        }
    }
    track_holds(b, level, settled);
}

static void estimate_bottom(hall_key_t *key, uint16_t v, uint16_t t) {
    hall_bottom_t *b = &key->bo;
    if (b->last_field == 0) {
        b->type       = BOTTOM_WEIGHT;
        b->weight     = BOTTOM_WEIGHT;
        b->last_field = v;
        b->last_us    = t;
        return;
    }
    if (b->type != BOTTOM_WEIGHT) {
        *b = (hall_bottom_t){.type = BOTTOM_WEIGHT, .weight = BOTTOM_WEIGHT, .last_field = v, .last_us = t,
                             .low = 4095, .estimate = 4095, .floor = 4095, .learned = b->learned};
        return;
    }
    uint16_t dt = (uint16_t)(t - b->last_us);
    if (dt <= 1000U) {
        return;
    }
    float field   = (float)v;
    float speed   = (field - (float)b->last_field) / ((float)dt / 1000.0f);
    b->speed      = speed;
    b->last_us    = t;
    b->last_field = v;

    if (b->stroke && b->settling) {
        if (b->settle_max < v) {
            b->settle_max = v;
        }
        if (b->settle_min > v) {
            b->settle_min = v;
        }
        uint16_t n      = (uint16_t)(b->settle_count + 1U);
        float    mean   = fmaf(b->settle_mean, (float)(int32_t)(n - 1), field) / (float)n;
        b->settle_mean  = mean;
        b->settle_count = n;
        bool steady     = fabsf(speed) <= 5.0f;
        if (steady && n != 0) {
            steady = fabsf(((float)b->settle_max - mean) - (mean - (float)b->settle_min)) <= 2.0f;
        }
        if (!steady) {
            b->stroke   = 0;
            b->settling = 0;
        } else if ((uint16_t)(t - b->settle_us) > 14999U) {
            bottom_settled(key);
        }
        return;
    }
    if (!b->stroke) {
        float fast = (float)(int32_t)((uint32_t)(((uint64_t)key->bottom * 0xba2e8ba3U) >> 36)) + 6.5f;
        if (!(speed > fast)) {
            return;
        }
        b->top_speed  = speed;
        b->settling   = 0;
        b->stroke_us  = t;
        b->slow_count = 0;
        b->stroke     = 1;
    } else if ((uint16_t)(t - b->stroke_us) > 25000U) {
        b->stroke = 0;
        return;
    }
    /* A reversal past a sixth of the top speed ends the stroke; three slow readings start a hold. */
    if (speed < -(b->top_speed * 0x1.555556p-3f)) {
        b->stroke = 0;
        return;
    }
    if (speed > b->top_speed) {
        b->top_speed = speed;
    }
    if (!(fabsf(speed) <= 2.0f)) {
        b->slow_count = 0;
        return;
    }
    if (++b->slow_count <= 2U) {
        return;
    }
    b->settle_mean  = field;
    b->settle_us    = t;
    b->settle_start = v;
    b->settle_max   = v;
    b->settle_min   = v;
    b->settle_count = 0;
    b->settling     = 1;
}

/* Stock's use of the estimate in its ADC handler, for a key past rest + 5. */
static void update_bottom(hall_key_t *key, uint16_t previous, uint16_t travel, uint16_t now_us) {
    hall_bottom_t *b = &key->bo;
    if (previous <= travel && b->last_field != 0) {
        b->last_field = previous;
        b->last_us    = now_us;
        b->stroke     = 0;
    }
    estimate_bottom(key, key->filtered, now_us);
    if (b->learned == 1) {
        if (b->estimate <= 4094U) {
            key->bottom = b->estimate;
            return;
        }
        b->learned = 0;
    } else if (b->learned != 0) {
        return;
    }
    if (key->filtered > key->bottom + BOTTOM_OVERSHOOT) {
        key->bottom = (uint16_t)(key->filtered - BOTTOM_OVERSHOOT);
    }
    if (b->settled_max != 0) {
        uint16_t cap    = (uint16_t)DIV255(b->settled_max * 229U);
        uint16_t capped = key->bottom >= cap ? cap : key->bottom;
        key->bottom     = key->rest >= capped ? key->rest : capped;
    }
    if (b->confidence > 149U || b->estimate < key->bottom) {
        key->bottom = b->estimate;
        b->learned  = 1;
    }
}

static void rapid_trigger(hall_key_t *key, const hall_config_t *config, uint16_t depth) {
    uint16_t actuation = to_12bit(config->actuation);
    if (actuation < MIN_ACTUATION) {
        actuation = MIN_ACTUATION;
    }
    uint16_t release = actuation <= LOW_ACTUATION ? LOW_RELEASE : (uint16_t)(actuation - RELEASE_HYSTERESIS);

    if (!config->rapid_trigger) {
        key->pressed = key->pressed ? depth >= release : depth >= actuation;
        return;
    }
    if (config->rt_ends_at_actuation ? depth < release : depth == 0) {
        key->rt_session = false;
        key->pressed    = false;
        return;
    }
    if (!key->rt_session) {
        if (!key->pressed && depth >= actuation) {
            key->rt_session = true;
            key->pressed    = true;
            key->extreme    = depth;
        }
        return;
    }
    int32_t lead = (int32_t)key->extreme - depth;
    if (key->pressed) {
        if (lead > to_12bit(config->rt_release)) {
            key->pressed = false;
        } else if (lead < -RT_FOLLOW) {
            key->extreme = depth;
        }
    } else if (lead < -(int32_t)to_12bit(config->rt_press) || depth == HALL_DEPTH_MAX) {
        key->pressed = true;
        key->extreme = depth;
    } else if (lead > RT_FOLLOW) {
        key->extreme = depth;
    }
}

/* Everything but the reading of a key at rest, which hall_key_travel handles itself. */
bool hall_key_travel_slow(hall_key_t *key, const hall_config_t *config, uint16_t now_us) {
    if (!key->sampled) {
        return key->pressed;
    }
    key->sampled = false;
    if (key->quiet != 0 && key->quiet-- <= QUIET_SCANS) {
        return key->pressed;
    }
    if (key->learning && learn_sample(&key->stats, key->field) == STATS_DONE) {
        learn_finish(key);
    }
    /* Stock does not count a key with no noise or no rest as moving. */
    bool     counts = key->noise != 0 && key->rest != 0;
    uint16_t travel = (uint16_t)(key->rest + TRAVEL_MARGIN);
    if (counts && ((key->learning && key->stats.state == STATS_MOVED) || key->filtered > travel + MOVING_MARGIN)) {
        key->moved = true;
    }
    if (key->filtered > travel) {
        update_bottom(key, key->previous, travel, now_us);
    } else if (key->previous <= travel) {
        return key->pressed;
    }
    key->depth = hall_depth(key, key->filtered);
    rapid_trigger(key, config, key->depth);
    return key->pressed;
}

bool hall_key_update(hall_key_t *key, const hall_config_t *config, uint16_t raw, uint16_t now_us) {
    hall_key_sample(key, raw);
    return hall_key_travel(key, config, now_us);
}

/*
 * Stock learns one group of keys at a time, by scan index (bank * 16 +
 * address): at boot banks 0-1 then banks 2-3, later each mux address across
 * all four banks. A group starts its keys on the scan after it is chosen and
 * moves on once every key in it is done.
 */
/* The n-th key of the current group: an address across the four banks, or at boot all of a bank pair. */
static uint8_t group_size(const hall_learn_t *learn) {
    return learn->booted ? 4U : 32U;
}

static uint8_t group_key(const hall_learn_t *learn, uint8_t n) {
    return (uint8_t)(learn->booted ? n * 16U + learn->group : learn->group * 32U + n);
}

static void choose_group(hall_learn_t *learn, hall_key_t *keys, uint8_t count) {
    for (uint8_t n = 0; n < group_size(learn); n++) {
        uint8_t i = group_key(learn, n);
        if (i < count && keys[i].calibrated) {
            keys[i].stats = (hall_stats_t){.state = STATS_RUNNING};
        }
    }
}

static void run_group(hall_learn_t *learn, hall_key_t *keys, uint8_t count, uint32_t now_ms) {
    bool busy = false;
    for (uint8_t n = 0; n < group_size(learn); n++) {
        uint8_t i = group_key(learn, n);
        if (i >= count) {
            continue;
        }
        hall_key_t *key = &keys[i];
        if (!key->calibrated || key->stats.state == STATS_DONE) {
            continue;
        }
        if (!key->learning || key->stats.state != STATS_RUNNING) {
            key->stats    = (hall_stats_t){.state = STATS_RUNNING};
            key->learning = true;
        }
        busy = true;
    }
    if (busy) {
        return;
    }
    if (++learn->group < (learn->booted ? 16U : 2U)) {
        choose_group(learn, keys, count);
        return;
    }
    learn->group    = 0;
    learn->booted   = true;
    learn->learning = false;
    learn->resting  = true;
    learn->round_ms = now_ms;
}

static bool any_calibrated(const hall_key_t *keys, uint8_t count) {
    for (uint8_t i = 0; i < count; i++) {
        if (keys[i].calibrated) {
            return true;
        }
    }
    return false;
}

/* Runs once a scan, so the loop over every key only reads what is almost always false. */
void hall_learn_scan(hall_learn_t *learn, hall_key_t *keys, uint8_t count, uint32_t now_ms) {
    bool moved = false;
    for (uint8_t i = 0; i < count; i++) {
        if (keys[i].moved) {
            moved         = true;
            keys[i].moved = false;
        }
    }
    if (moved) {
        learn->moving   = true;
        learn->moved_ms = now_ms;
        if (learn->learning) {
            learn->learning = false;
            for (uint8_t n = 0; n < group_size(learn); n++) {
                uint8_t i = group_key(learn, n);
                if (i < count) {
                    keys[i].learning = false;
                }
            }
        }
    }
    if (!learn->learning) {
        if (learn->resting && now_ms - learn->round_ms > ROUND_MS) {
            learn->resting = false;
        }
        if (learn->moving && now_ms - learn->moved_ms > IDLE_MS) {
            learn->moving = false;
        }
        if (learn->moving || learn->resting) {
            return;
        }
        if (learn->settling < SETTLE_SCANS) {
            learn->settling += any_calibrated(keys, count);
            return;
        }
        learn->learning = true;
        learn->moved_ms = now_ms;
        choose_group(learn, keys, count);
    }
    run_group(learn, keys, count, now_ms);
}

uint8_t hall_snappy_lead(uint16_t a_depth, uint16_t b_depth) {
    int32_t lead = (int32_t)a_depth - b_depth;
    if (a_depth > 4013 && b_depth > 4013) {
        return HALL_SNAPPY_BOTH;
    }
    return lead > 159 ? HALL_SNAPPY_A : lead < -159 ? HALL_SNAPPY_B : HALL_SNAPPY_LEVEL;
}

void hall_rappy_snappy(bool *a_on, bool *b_on, uint8_t lead, uint8_t *state) {
    if (*a_on && *b_on) {
        if (lead != HALL_SNAPPY_LEVEL) {
            *state = lead;
        }
    } else {
        *state = (uint8_t)(*a_on | *b_on << 1);
    }
    *a_on = *state & 1;
    *b_on = *state >> 1 & 1;
}
