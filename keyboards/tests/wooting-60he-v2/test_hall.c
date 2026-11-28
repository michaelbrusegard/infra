#include <stdio.h>
#include <stdlib.h>

#include "sensor.h"

/* The keymap's profile, from its config.h. */
static const hall_config_t profile = {
    .actuation = HALL_ACTUATION, .rt_press = HALL_RT_PRESS, .rt_release = HALL_RT_RELEASE,
    .rapid_trigger = HALL_RAPID_TRIGGER, .rt_ends_at_actuation = HALL_RT_ENDS_AT_ACTUATION,
};

/*
 * Answers of the stock 2.13.1 application, run in Unicorn on the same
 * inputs: its grouped boot calibration, then in Tachyon mode its batch ADC
 * handler, main task and sensor-learning task fed one reading per key per
 * scan, with Michael's slot 0 profile and Rappy Snappy item loaded through
 * its own decoders.
 */

/* Depth at a filtered field, from stock's travel routine. */
static const uint16_t stock_depth[][4] = {
    {302, 1250, 307, 0},    {302, 1250, 308, 95},   {302, 1250, 320, 284},  {302, 1250, 400, 1252},
    {302, 1250, 600, 2535}, {302, 1250, 900, 3469}, {302, 1250, 1200, 4021}, {302, 1250, 1249, 4093},
    {302, 1250, 1250, 4095}, {302, 1250, 1500, 4095}, {60, 1250, 307, 2009}, {60, 1250, 400, 2412},
    {60, 1250, 900, 3622},  {900, 1250, 900, 0},    {900, 1250, 1200, 3886}, {900, 1250, 1249, 4091},
    {303, 1118, 320, 311},  {303, 1118, 600, 2730}, {303, 1118, 900, 3672}, {303, 1118, 1200, 4095},
};

typedef struct {
    uint32_t frames;
    int32_t  from, to;
} segment_t;

typedef struct {
    uint16_t         boot_field;
    uint8_t          noise;
    uint32_t         seed;
    const segment_t *segments;
    uint8_t          count;
} source_t;

typedef struct {
    uint32_t frame;
    uint8_t  bits;
} edge_t;

typedef struct {
    uint32_t frame;
    uint16_t value;
} edge16_t;

typedef struct {
    const char     *name;
    uint32_t        period_us;
    source_t        sources[6];
    const edge_t   *rt;
    uint8_t         rt_count;
    const edge_t   *out;
    uint8_t         out_count;
    uint16_t        boot_rest, boot_noise, end_rest, end_noise;
    uint32_t        relearned;
    const edge16_t *bottoms[2];
    uint8_t         bottom_counts[2];
} fixture_t;

/* The six keys the fixtures drive: A, D and the address 0 key of each bank, by scan index, and their mux addresses. */
static const uint8_t slots[6]   = {8, 29, 0, 16, 32, 48};
static const uint8_t address[6] = {8, 13, 0, 0, 0, 0};

typedef struct {
    uint32_t x;
    uint32_t i, left, seg;
    int32_t  from, to;
    const source_t *s;
} gen_t;

static int lcg_noise(uint32_t *x, uint8_t n) {
    *x = (*x * 1103515245u + 12345u) & 0x7fffffffu;
    return n ? (int)((*x >> 16) % (2U * n + 1U)) - n : 0;
}

static int32_t floor_div(int32_t a, int32_t b) {
    int32_t q = a / b;
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q;
}

static uint16_t clamp_raw(int32_t v) {
    return (uint16_t)(v < 0 ? 0 : v > 4095 ? 4095 : v);
}

static int32_t gen_field(gen_t *g) {
    const segment_t *s = &g->s->segments[g->seg];
    int32_t          f = s->from + floor_div((s->to - s->from) * (int32_t)(g->i + 1), (int32_t)s->frames);
    if (++g->i == s->frames && g->seg + 1 < g->s->count) {
        g->seg++;
        g->i = 0;
    } else if (g->i == s->frames) {
        g->i--;
    }
    return f;
}

static const segment_t idle_only[] = {{100000, 300, 300}};

static const segment_t single_a[] = {
    {1300, 300, 300},
    {200, 300, 1250}, {100, 1250, 1250}, {200, 1250, 300}, {200, 300, 300},
    {60, 300, 1250},  {20, 1250, 1250},  {60, 1250, 300},  {200, 300, 300},
    {80, 300, 700},   {40, 700, 560},    {40, 560, 700},   {40, 700, 560}, {80, 560, 300}, {300, 300, 300},
};
static const edge_t single_rt[] = {{1307, 1}, {1668, 0}, {2002, 1}, {2100, 0}, {2346, 1}, {2541, 0}};

static const segment_t pair_a[] = {
    {1300, 300, 300}, {100, 300, 800},   {100, 800, 800},   {100, 800, 800},  {100, 800, 1000}, {100, 1000, 600},
    {100, 600, 1249}, {100, 1249, 1249}, {100, 1249, 300},  {100, 300, 700},  {100, 700, 300},  {300, 300, 300},
};
static const segment_t pair_d[] = {
    {1300, 300, 300},  {100, 300, 300},   {100, 300, 810},   {100, 810, 1000}, {100, 1000, 1000}, {100, 1000, 1100},
    {100, 1100, 1249}, {100, 1249, 1249}, {100, 1249, 900},  {100, 900, 700},  {100, 700, 300},   {300, 300, 300},
};
static const edge_t pair_rt[]  = {{1306, 1}, {1406, 3}, {1762, 2}, {1809, 3}, {2034, 2}, {2094, 0}, {2107, 1}, {2236, 0}};
static const edge_t pair_out[] = {{1306, 1}, {1527, 2}, {1892, 3}, {2015, 2}, {2094, 0}, {2107, 1}, {2236, 0}};

/* Held at 900 through boot, released, pressed, then idle until stock relearns its rest. */
static const segment_t held_a[] = {
    {400, 900, 900},  {60, 900, 300},  {200, 300, 300},
    {200, 300, 1250}, {100, 1250, 1250}, {200, 1250, 300}, {200, 300, 300},
    {24000, 300, 300},
    {200, 300, 1250}, {100, 1250, 1250}, {200, 1250, 300}, {200, 300, 300},
};
static const edge_t held_rt[] = {{790, 1}, {985, 0}, {25367, 1}, {25729, 0}};

/* Ten fast presses on A to a 1260 field and on D to 1100, each held 25 ms, overlapping. */
#define FAST_A {40, 300, 1260}, {200, 1260, 1260}, {40, 1260, 300}, {200, 300, 300}
#define FAST_D {30, 300, 1100}, {200, 1100, 1100}, {30, 1100, 300}, {220, 300, 300}
static const segment_t bottom_a[] = {{1300, 300, 300}, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A, FAST_A};
static const segment_t bottom_d[] = {{1300, 300, 300}, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D, FAST_D};
static const edge_t    bottom_rt[] = {
    {1301, 3}, {1543, 1}, {1557, 0}, {1780, 2}, {1781, 3}, {2023, 1}, {2037, 0}, {2260, 2}, {2261, 3}, {2503, 1}, {2517, 0},
    {2740, 2}, {2741, 3}, {2983, 1}, {2997, 0}, {3220, 2}, {3221, 3}, {3461, 1}, {3475, 0}, {3700, 2}, {3701, 3}, {3941, 1},
    {3955, 0}, {4180, 2}, {4181, 3}, {4421, 1}, {4435, 0}, {4661, 3}, {4901, 1}, {4915, 0}, {5140, 2}, {5141, 3}, {5381, 1},
    {5395, 0}, {5621, 3}, {5861, 1}, {5875, 0},
};
static const edge_t bottom_out[] = {
    {1337, 1}, {1489, 3}, {1537, 1}, {1557, 0}, {1780, 2}, {1812, 3}, {2017, 1}, {2037, 0}, {2260, 2}, {2292, 3}, {2497, 1},
    {2517, 0}, {2740, 2}, {2772, 3}, {2977, 1}, {2997, 0}, {3220, 2}, {3252, 3}, {3454, 1}, {3475, 0}, {3700, 2}, {3736, 3},
    {3934, 1}, {3955, 0}, {4180, 2}, {4216, 3}, {4414, 1}, {4435, 0}, {4661, 2}, {4696, 3}, {4894, 1}, {4915, 0}, {5140, 2},
    {5176, 3}, {5374, 1}, {5395, 0}, {5621, 2}, {5656, 3}, {5854, 1}, {5875, 0},
};
static const edge16_t bottom_moves_a[] = {{1498, 1129}, {3418, 1217}};

/* Six fast presses to the nominal 1250 field with readings ±6, and the same on a weak magnet resting at 60, inside the 79 window. */
#define FAST_NOMINAL(rest) {40, rest, 1250}, {200, 1250, 1250}, {40, 1250, rest}, {220, rest, rest}
static const segment_t noisy_a[] = {{1300, 300, 300}, FAST_NOMINAL(300), FAST_NOMINAL(300), FAST_NOMINAL(300),
                                    FAST_NOMINAL(300), FAST_NOMINAL(300), FAST_NOMINAL(300)};
static const segment_t weak_a[]  = {{1300, 60, 60}, FAST_NOMINAL(60), FAST_NOMINAL(60), FAST_NOMINAL(60),
                                    FAST_NOMINAL(60), FAST_NOMINAL(60), FAST_NOMINAL(60)};
static const edge_t    noisy_rt[] = {{1301, 1}, {1557, 0}, {1801, 1}, {2058, 0}, {2301, 1}, {2557, 0},
                                     {2801, 1}, {3057, 0}, {3301, 1}, {3555, 0}, {3801, 1}, {4055, 0}};
static const edge_t    weak_rt[]  = {{1300, 1}, {1557, 0}, {1800, 1}, {2057, 0}, {2300, 1}, {2557, 0},
                                     {2800, 1}, {3057, 0}, {3300, 1}, {3557, 0}, {3800, 1}, {4057, 0}};
static const edge16_t  noisy_moves[] = {{1498, 1118}, {3499, 1205}};
static const edge16_t  weak_moves[]  = {{1498, 1120}};
static const edge16_t bottom_moves_d[] = {{1489, 986}, {3409, 1064}};

#define N(a) (uint8_t)(sizeof(a) / sizeof((a)[0]))
#define IDLE(seed) {300, 2, seed, idle_only, 1}
#define IDLE6(seed) {300, 6, seed, idle_only, 1}

static const fixture_t fixtures[] = {
    {"single key", 125, {{300, 2, 1, single_a, N(single_a)}, IDLE(10), IDLE(11), IDLE(12), IDLE(13), IDLE(14)},
     single_rt, N(single_rt), single_rt, N(single_rt), 307, 2, 303, 4, 0, {0}, {0}},
    {"A and D", 125, {{300, 2, 1, pair_a, N(pair_a)}, {300, 2, 2, pair_d, N(pair_d)}, IDLE(10), IDLE(11), IDLE(12), IDLE(13)},
     pair_rt, N(pair_rt), pair_out, N(pair_out), 307, 2, 303, 4, 0, {0}, {0}},
    {"held at boot", 1000, {{900, 2, 1, held_a, N(held_a)}, IDLE(10), IDLE(11), IDLE(12), IDLE(13), IDLE(14)},
     held_rt, N(held_rt), held_rt, N(held_rt), 907, 2, 302, 4, 7025, {0}, {0}},
    {"bottom-out estimate", 125, {{300, 2, 1, bottom_a, N(bottom_a)}, {300, 2, 2, bottom_d, N(bottom_d)}, IDLE(10), IDLE(11), IDLE(12), IDLE(13)},
     bottom_rt, N(bottom_rt), bottom_out, N(bottom_out), 307, 2, 303, 4, 0, {bottom_moves_a, bottom_moves_d}, {N(bottom_moves_a), N(bottom_moves_d)}},
    {"noisy key", 125, {{300, 6, 1, noisy_a, N(noisy_a)}, IDLE6(10), IDLE6(11), IDLE6(12), IDLE6(13), IDLE6(14)},
     noisy_rt, N(noisy_rt), noisy_rt, N(noisy_rt), 306, 7, 303, 10, 0, {noisy_moves, NULL}, {N(noisy_moves), 0}},
    {"weak magnet", 125, {{60, 2, 1, weak_a, N(weak_a)}, IDLE(10), IDLE(11), IDLE(12), IDLE(13), IDLE(14)},
     weak_rt, N(weak_rt), weak_rt, N(weak_rt), 5, 0, 2, 0, 0, {weak_moves, NULL}, {N(weak_moves), 0}},
};

static uint32_t total_frames(const source_t *s) {
    uint32_t n = 0;
    for (uint8_t i = 0; i < s->count; i++) n += s->segments[i].frames;
    return n;
}

static void check_edges(const char *name, const char *what, const edge_t *want, uint8_t want_count, const edge_t *got, uint8_t got_count) {
    CHECK(got_count == want_count, "%s %s: %u edges, stock %u", name, what, got_count, want_count);
    for (uint8_t i = 0; i < want_count && i < got_count; i++) {
        CHECK(got[i].bits == want[i].bits && got[i].frame == want[i].frame, "%s %s edge %u: frame %u bits %u, stock frame %u bits %u", name, what, i,
              got[i].frame, got[i].bits, want[i].frame, want[i].bits);
    }
}

static void test_stock_fixture(const fixture_t *fx) {
    static hall_key_t keys[64];
    hall_learn_t      learn  = {0};
    uint8_t           snappy = 0;
    gen_t             gens[6];
    for (uint8_t i = 0; i < 64; i++) hall_key_reset(&keys[i]);
    for (uint8_t j = 0; j < 6; j++) {
        gens[j] = (gen_t){.x = fx->sources[j].seed, .s = &fx->sources[j]};
        uint32_t boot = fx->sources[j].seed + 1000;
        for (uint8_t n = 0; n < HALL_BOOT_SAMPLES; n++) {
            hall_key_update(&keys[slots[j]], &profile, clamp_raw(2048 + fx->sources[j].boot_field + lcg_noise(&boot, fx->sources[j].noise)), 0);
        }
    }
    hall_key_t *a = &keys[slots[0]], *d = &keys[slots[1]];
    CHECK(a->rest == fx->boot_rest && a->noise == fx->boot_noise, "%s: boot rest %u noise %u, stock %u %u", fx->name, a->rest, a->noise, fx->boot_rest,
          fx->boot_noise);

    edge_t   rt[48], out[48];
    edge16_t moves[2][8];
    uint8_t  moves_n[2] = {0, 0};
    uint16_t bottoms[2] = {a->bottom, d->bottom};
    uint8_t  rt_n = 0, out_n = 0, rt_prev = 0, out_prev = 0;
    uint32_t relearned = 0;
    uint16_t rest      = a->rest;
    uint32_t frames    = total_frames(&fx->sources[0]);
    for (uint32_t n = 0; n < frames; n++) {
        uint16_t raws[6];
        for (uint8_t j = 0; j < 6; j++) raws[j] = clamp_raw(2048 + gen_field(&gens[j]) + lcg_noise(&gens[j].x, fx->sources[j].noise));
        for (uint8_t j = 0; j < 6; j++) {
            /* Stock's batch handler reads an address a sixteenth of a scan after the one before. */
            uint32_t us = n * fx->period_us + address[j] * fx->period_us / 16;
            hall_key_update(&keys[slots[j]], &profile, raws[j], (uint16_t)us);
        }
        hall_learn_scan(&learn, keys, 64, (uint32_t)(((uint64_t)n + 1) * fx->period_us / 1000));
        bool    a_on = a->pressed, d_on = d->pressed;
        uint8_t rt_bits = (uint8_t)(a_on | d_on << 1);
        hall_rappy_snappy(&a_on, &d_on, hall_snappy_lead(a->depth, d->depth), &snappy);
        uint8_t out_bits = (uint8_t)(a_on | d_on << 1);
        if (rt_bits != rt_prev && rt_n < 48) rt[rt_n++] = (edge_t){n, rt_bits};
        if (out_bits != out_prev && out_n < 48) out[out_n++] = (edge_t){n, out_bits};
        for (uint8_t j = 0; j < 2; j++) {
            uint16_t now = keys[slots[j]].bottom;
            if (now != bottoms[j] && moves_n[j] < 8) moves[j][moves_n[j]++] = (edge16_t){n, now};
            bottoms[j] = now;
        }
        rt_prev  = rt_bits;
        out_prev = out_bits;
        if (a->rest != rest && !relearned && n > 0) relearned = n;
        rest = a->rest;
    }
    check_edges(fx->name, "Rapid Trigger", fx->rt, fx->rt_count, rt, rt_n);
    check_edges(fx->name, "Rappy Snappy", fx->out, fx->out_count, out, out_n);
    for (uint8_t j = 0; j < 2; j++) {
        CHECK(moves_n[j] == fx->bottom_counts[j], "%s key %u: bottom-out moved %u times, stock %u", fx->name, j, moves_n[j], fx->bottom_counts[j]);
        for (uint8_t i = 0; i < moves_n[j] && i < fx->bottom_counts[j]; i++) {
            CHECK(moves[j][i].frame == fx->bottoms[j][i].frame && moves[j][i].value == fx->bottoms[j][i].value,
                  "%s key %u bottom-out move %u: %u at frame %u, stock %u at %u", fx->name, j, i, moves[j][i].value, moves[j][i].frame,
                  fx->bottoms[j][i].value, fx->bottoms[j][i].frame);
        }
    }
    CHECK(a->rest == fx->end_rest && a->noise == fx->end_noise, "%s: learned rest %u noise %u, stock %u %u", fx->name, a->rest, a->noise, fx->end_rest,
          fx->end_noise);
    if (fx->relearned) {
        CHECK(relearned == fx->relearned, "%s: rest relearned at frame %u, stock %u", fx->name, relearned, fx->relearned);
    }
    printf("%s: matches stock 2.13.1 over %u scans\n", fx->name, frames);
}

static void test_depth(void) {
    for (size_t i = 0; i < sizeof(stock_depth) / sizeof(stock_depth[0]); i++) {
        const uint16_t *t = stock_depth[i];
        hall_key_t      k = {.rest = t[0], .bottom = t[1]};
        int             d = hall_depth(&k, t[2]);
        CHECK(d == t[3], "depth at %u (rest %u, bottom %u) is %d, stock %u", t[2], t[0], t[1], d, t[3]);
    }
    hall_key_t k    = {.rest = 300, .bottom = 1250};
    uint16_t   last = 0;
    for (uint16_t field = 0; field <= 1300; field++) {
        uint16_t depth = hall_depth(&k, field);
        CHECK(depth >= last, "depth falls from %u to %u at field %u", last, depth, field);
        last = depth;
    }
}

static void test_field(void) {
    CHECK(hall_field(2048) == 0, "midrail");
    CHECK(hall_field(2048 + 79) == 0 && hall_field(2048 - 79) == 0, "window edge inside");
    CHECK(hall_field(2048 + 80) == 80 && hall_field(2048 - 80) == 80, "window edge outside");
    CHECK(hall_field(0) == 2048 && hall_field(4095) == 2047, "rails");
}

/* Readings 125 us apart, as a scan of the board. */
static uint32_t clock_us;

static bool update(hall_key_t *k, uint16_t raw) {
    clock_us += 125;
    return hall_key_update(k, &profile, raw, (uint16_t)clock_us);
}

static void boot(hall_key_t *k, const sensor_t *s, double mm) {
    hall_key_reset(k);
    for (unsigned i = 0; i < HALL_BOOT_SAMPLES; i++) update(k, sensor_raw(s, mm));
}

static int run(hall_key_t *k, const sensor_t *s, double mm, int scans) {
    int presses = 0;
    for (int i = 0; i < scans; i++) {
        bool was = k->pressed;
        presses += update(k, sensor_raw(s, mm)) && !was;
    }
    return presses;
}

/* Move from a to b in 0.005 mm steps, returning the depth where the state first flips (or -1). */
static double sweep(hall_key_t *k, const sensor_t *s, double a, double b) {
    bool   start = k->pressed;
    double step  = a < b ? 0.005 : -0.005;
    for (double mm = a; step > 0 ? mm <= b + 1e-9 : mm >= b - 1e-9; mm += step) {
        update(k, sensor_raw(s, mm));
        if (k->pressed != start) return mm;
    }
    return -1;
}

static void test_thresholds(int polarity) {
    sensor_t   s = {.rest_field = 300, .bottom_field = 1250, .polarity = polarity, .noise = 0};
    hall_key_t k;
    boot(&k, &s, 0);
    CHECK(k.calibrated && k.noise == 0, "calibrated without noise (pol %d)", polarity);
    double act = sweep(&k, &s, 0, 4.0);
    run(&k, &s, 2.0, 1);
    double rel = sweep(&k, &s, 2.0, 0);
    double low = rel - 0.3;
    run(&k, &s, low, 1);
    double re = sweep(&k, &s, low, 4.0);
    printf("pol %+d, no noise: actuates at %.3f mm, RT releases at %.3f after 2.0, re-presses %.3f above a %.3f trough\n", polarity, act, rel, re - low, low);
    /* Stock's grouped calibration rests a key this quiet 5 counts higher, so it actuates past the profile's 0.39 mm. */
    CHECK(fabs(act - 0.46) < 0.02, "actuation near 0.46 mm");
    CHECK(fabs(2.0 - rel - 0.55) < 0.02, "RT release near 0.55 mm");
    CHECK(fabs(re - low - 0.20) < 0.02, "RT press near 0.20 mm");
    run(&k, &s, 0.29, 1);
    CHECK(!k.pressed && !k.rt_session, "below actuation less 96 ends the session");
}

static void test_quiet_keys(void) {
    for (int noise = 2; noise <= 40; noise += 38) {
        sensor_t   s = {.rest_field = 300, .bottom_field = 1250, .polarity = 1, .noise = noise};
        hall_key_t k;
        boot(&k, &s, 0);
        int presses = run(&k, &s, 0, 50000);
        CHECK(presses == 0, "%d phantom presses at rest, noise %d", presses, noise);
    }
    for (int rail = 0; rail <= 1; rail++) {
        hall_key_t k = {0};
        int        presses = 0;
        for (int i = 0; i < 2000; i++) presses += update(&k, rail ? 4095 : 0);
        CHECK(presses == 0, "stuck at rail %d: %d presses", rail, presses);
    }
    hall_key_t k       = {0};
    int        presses = 0;
    for (int i = 0; i < 20000; i++) presses += update(&k, (uint16_t)(rnd() * 4096));
    CHECK(presses == 0, "floating input: %d presses", presses);
}

static void test_weak_and_strong(void) {
    sensor_t   weak = {.rest_field = 60, .bottom_field = 1250, .polarity = 1, .noise = 2};
    hall_key_t k;
    boot(&k, &weak, 0);
    CHECK(run(&k, &weak, 0, 5000) == 0, "weak magnet at rest");
    double act = sweep(&k, &weak, 0, 4.0);
    printf("weak magnet (rest field 60, inside the 79 window): actuates at %.3f mm\n", act);
    CHECK(act > 0, "weak magnet actuates");

    sensor_t strong = {.rest_field = 300, .bottom_field = 1600, .polarity = 1, .noise = 0};
    boot(&k, &strong, 0);
    run(&k, &strong, 4.0, 3);
    CHECK(k.bottom == 1600 - 240 && k.depth == HALL_DEPTH_MAX, "bottom-out past nominal moves to 240 below it, bottom %u", k.bottom);
}

/* A board of keys at rest, one of them typed on, with the learning schedule running. */
typedef struct {
    hall_key_t   keys[64];
    hall_learn_t learn;
    sensor_t     s;
    uint32_t     ms;
} board_t;

static void board_boot(board_t *b, double held_mm) {
    for (int i = 0; i < 64; i++) hall_key_reset(&b->keys[i]);
    b->learn = (hall_learn_t){0};
    b->ms    = 0;
    for (unsigned n = 0; n < HALL_BOOT_SAMPLES; n++) {
        for (int i = 0; i < 64; i++) hall_key_update(&b->keys[i], &profile, sensor_raw(&b->s, i == 8 ? held_mm : 0), (uint16_t)(n * 1000U));
    }
}

/* Scans every key once per ms with key 8 at mm; returns key 8's new presses. */
static int board_run(board_t *b, double mm, uint32_t ms) {
    int presses = 0;
    for (uint32_t t = 0; t < ms; t++) {
        bool was = b->keys[8].pressed;
        for (int i = 0; i < 64; i++) hall_key_update(&b->keys[i], &profile, sensor_raw(&b->s, i == 8 ? mm : 0), (uint16_t)(b->ms * 1000U + i * 15U));
        hall_learn_scan(&b->learn, b->keys, 64, ++b->ms);
        presses += b->keys[8].pressed && !was;
    }
    return presses;
}

static void test_held_at_boot(void) {
    static board_t b = {.s = {.rest_field = 300, .bottom_field = 1250, .polarity = -1, .noise = 2}};
    board_boot(&b, 3.0);
    CHECK(board_run(&b, 3.0, 500) == 0, "held at boot reads released");
    board_run(&b, 0, 50);
    CHECK(!b.keys[8].pressed && b.keys[8].rest > 600, "released below its learned rest reads released, rest %u", b.keys[8].rest);
    uint32_t start = b.ms, back = 0;
    while (b.ms - start < 30000 && !back) {
        board_run(&b, 0, 100);
        if (b.keys[8].rest < 330) back = b.ms - start;
    }
    printf("held 3 mm at boot: rest relearned %u ms after release\n", back);
    CHECK(back > 0 && back < 26000, "rest relearned within 26 s of release");
    CHECK(board_run(&b, 1.0, 5) == 1, "presses normally after relearning");
}

static void test_drift(void) {
    for (int dir = -1; dir <= 1; dir += 2) {
        static board_t b;
        b.s = (sensor_t){.rest_field = 300, .bottom_field = 1250, .polarity = 1, .noise = 2};
        board_boot(&b, 0);
        int presses = 0;
        for (int sec = 0; sec < 120; sec++) {
            b.s.rest_field += dir * 0.4;
            b.s.bottom_field += dir * 0.4;
            presses += board_run(&b, 0, 1000);
        }
        b.s.noise = 0;
        hall_key_t *k   = &b.keys[8];
        double      act = sweep(k, &b.s, 0, 4.0);
        printf("rest drift %+d counts over 120 s: %d phantom presses, rest %u for a field of %.0f, then actuates at %.3f mm\n", dir * 48, presses, k->rest,
               b.s.rest_field, act);
        /* Stock relearns at most every 20 s, so its rest trails a drift by up to 20 s of it plus its 2-count margin. */
        CHECK(presses == 0 && fabs(k->rest - b.s.rest_field) <= 12 && act > 0.25 && act < 0.65, "drift %d", dir);
    }
}

static void snappy(bool *a, uint16_t a_depth, bool *d, uint16_t d_depth, uint8_t *s) {
    hall_rappy_snappy(a, d, hall_snappy_lead(a_depth, d_depth), s);
}

static void test_rappy_snappy(void) {
    uint8_t s = 0;
    bool    a, d;
    a = true;  d = true;  snappy(&a, 2000, &d, 2000, &s);
    CHECK(!a && !d, "level from the start: neither");
    a = true;  d = false; snappy(&a, 2000, &d, 0, &s);
    CHECK(a && !d, "a alone");
    a = true;  d = true;  snappy(&a, 2000, &d, 2159, &s);
    CHECK(a && !d, "d within 159 keeps a");
    a = true;  d = true;  snappy(&a, 2000, &d, 2160, &s);
    CHECK(!a && d, "d deeper by 160 takes over");
    a = true;  d = true;  snappy(&a, 2100, &d, 2160, &s);
    CHECK(!a && d, "a back within 159 stays off");
    a = true;  d = true;  snappy(&a, 4014, &d, 4014, &s);
    CHECK(a && d, "both past 4013: both");
    a = true;  d = true;  snappy(&a, 4000, &d, 3990, &s);
    CHECK(a && d, "both within 159 after that: both");
    a = false; d = true;  snappy(&a, 0, &d, 3000, &s);
    CHECK(!a && d, "a released hands to d");
}

int main(void) {
    for (size_t i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); i++) test_stock_fixture(&fixtures[i]);
    test_field();
    test_depth();
    test_thresholds(1);
    test_thresholds(-1);
    test_quiet_keys();
    test_weak_and_strong();
    test_held_at_boot();
    test_drift();
    test_rappy_snappy();
    printf(failures ? "hall: %d FAILED\n" : "hall: all passed\n", failures);
    return failures != 0;
}
