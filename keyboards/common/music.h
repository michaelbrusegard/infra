#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "color.h"

/*
 * Music lighting, for a board that defines LIGHTING_MUSIC and hands the
 * host's latest report to lighting_board_music(). While the host says a
 * player is playing, and has said so within MUSIC_TIMEOUT_MS, the board is
 * a spectrum analyser: one contour, bass at the left edge of the board and
 * treble at the right, that rises from the bottom row as the music gets
 * louder, with dark space above it.
 *
 * The contour runs through the host's MUSIC_BANDS energies, each blended a
 * little with its neighbours and squared, so quiet music leaves most of the
 * board dark and only the loud parts reach up. A band rises only as far as
 * its last two reports agree, so a lone report that jumps shows nothing and
 * an accent shows by its second. The host's levels fall slowly, so no lone
 * report drops far. Columns rise at MUSIC_RISE and fall at MUSIC_FALL a
 * second, and a band stands at most MUSIC_SLOPE below its neighbours, so
 * the contour flows and every lit key touches a lit key under it.
 *
 * A key spans halfway to the keys either side of it, by the LEDs' physical
 * positions, so each staggered row samples the contour where its keys sit
 * and the split space bar's wide keys span more. A key lights as far as the
 * highest the contour reaches within its span reaches into it. The key the
 * contour ends in is lifted a little towards white, fading into the key
 * above as it rises, so the top of the music is lit but nothing is lit
 * apart from it.
 *
 * The colours are a palette of three, laid across the board and still: the
 * bass end shows the album art's first colour, the treble end its second,
 * and the middle turns from one to the other along the shorter way round
 * the wheel. A key keeps its colour however high the contour stands, so
 * only the music moves. Art too close to one colour gets an accent turned
 * MUSIC_ACCENT from it in the middle. A grey, white or black colour stands
 * in as one turned MUSIC_ACCENT from the other, and with no colour in the
 * art at all, or none, the board's own gold and violet meet in rose. Every
 * colour is at least MUSIC_SATURATION saturated, so dull art still shows.
 *
 * Starting, stopping and new art crossfade over MUSIC_FADE_MS. Stopping
 * fades the contour out as it stands, and with no music playing it is the
 * stock noise exactly. Trails, the Fn layer and the
 * Caps Lock key draw over it as they do over the noise.
 */

#define MUSIC_BANDS 16
#define MUSIC_TIMEOUT_MS 1500
#define MUSIC_FADE_MS 300

/* Heights run from 0 at the bottom of the board to 255 at its top. */
#define MUSIC_RISE 8192
#define MUSIC_FALL 512
#define MUSIC_SLOPE 96
/* How much of a band's height comes from each neighbour, out of 8. */
#define MUSIC_SPREAD 1
/* How far the key the contour ends in is lifted towards white, out of 255. */
#define MUSIC_EDGE_WHITE 72

/* Hues are out of 256 around the wheel, saturations and values out of 255. */
#define MUSIC_GOLD_HUE 38
#define MUSIC_VIOLET_HUE 192
/* An art colour less saturated or darker than this has no colour to show. */
#define MUSIC_ART_SATURATION 64
#define MUSIC_ART_VALUE 48
#define MUSIC_SATURATION 200
/* Art colours closer than MUSIC_CLOSE get an accent MUSIC_ACCENT round from the first. */
#define MUSIC_CLOSE 24
#define MUSIC_ACCENT 40
/* How far in from each edge the board shows the bass or treble colour alone, out of 255. */
#define MUSIC_END 32

typedef struct {
    bool    playing, art;
    rgb_t   a, b;
    uint8_t bands[MUSIC_BANDS];
    /* timer_read32() when it came. */
    uint32_t at;
} music_report_t;

/*
 * Where an LED sits: how far across the board, 0 to 255, how wide its key
 * is on that scale, and the heights its key spans, from the bottom.
 */
typedef struct {
    uint8_t across, wide, low, high;
} music_spot_t;

/* How far it is into the music look, 0 being stock, and the palette at full brightness. */
typedef struct {
    uint8_t on;
    rgb_t   bass, mid, treble;
} music_look_t;

typedef struct {
    /* Fading from `from` to `to` since `at`. */
    music_look_t from, to, shown;
    uint32_t     at;
    /* The last two reports' energies, newest first, and when the newest came. */
    uint8_t  heard[2][MUSIC_BANDS];
    uint32_t heard_at;
    bool     hearing;
    /* Heights by band, in 1/256ths. */
    uint16_t level[MUSIC_BANDS];
    uint32_t now;
} music_t;

static inline uint8_t music_mix(uint8_t from, uint8_t to, uint8_t amount) {
    return from + (to - from) * amount / 255;
}

static inline rgb_t music_mix_rgb(rgb_t from, rgb_t to, uint8_t amount) {
    return (rgb_t){music_mix(from.r, to.r, amount), music_mix(from.g, to.g, amount), music_mix(from.b, to.b, amount)};
}

static inline rgb_t music_scale(rgb_t c, uint8_t value) {
    return (rgb_t){c.r * value / 255, c.g * value / 255, c.b * value / 255};
}

static inline uint8_t music_top(rgb_t c) {
    return c.r > c.g ? (c.r > c.b ? c.r : c.b) : (c.g > c.b ? c.g : c.b);
}

static inline bool music_same_rgb(rgb_t x, rgb_t y) {
    return x.r == y.r && x.g == y.g && x.b == y.b;
}

static inline bool music_same(music_look_t x, music_look_t y) {
    return x.on == y.on && music_same_rgb(x.bass, y.bass) && music_same_rgb(x.mid, y.mid) && music_same_rgb(x.treble, y.treble);
}

/* A fully saturated colour at `hue` and `value`. */
static inline rgb_t music_hue(uint8_t hue, uint8_t value) {
    uint8_t  sector = hue / 43, part = (hue - sector * 43) * 6;
    uint16_t rise = value * part / 255, fall = value - rise;
    switch (sector) {
        case 0:
            return (rgb_t){value, rise, 0};
        case 1:
            return (rgb_t){fall, value, 0};
        case 2:
            return (rgb_t){0, value, rise};
        case 3:
            return (rgb_t){0, fall, value};
        case 4:
            return (rgb_t){rise, 0, value};
        default:
            return (rgb_t){value, 0, fall};
    }
}

/* A colour's hue, out of 256, and how saturated it is, out of 255. */
static inline uint8_t music_hue_of(rgb_t c, uint8_t *saturation) {
    uint8_t top = music_top(c);
    uint8_t low = c.r < c.g ? (c.r < c.b ? c.r : c.b) : (c.g < c.b ? c.g : c.b);
    int16_t span = top - low;
    *saturation  = top ? span * 255 / top : 0;
    if (!span) {
        return 0;
    }
    int16_t hue = top == c.r ? 43 * (c.g - c.b) / span : top == c.g ? 85 + 43 * (c.b - c.r) / span : 171 + 43 * (c.r - c.g) / span;
    return (uint8_t)hue;
}

/* A palette colour at full brightness, at least MUSIC_SATURATION saturated. */
static inline rgb_t music_tone(uint8_t hue, uint8_t saturation) {
    saturation = saturation > MUSIC_SATURATION ? saturation : MUSIC_SATURATION;
    return music_mix_rgb((rgb_t){255, 255, 255}, music_hue(hue, 255), saturation);
}

/* The palette for a playing report's art. */
static inline void music_palette(const music_report_t *report, music_look_t *look) {
    uint8_t sa, sb, ha = music_hue_of(report->a, &sa), hb = music_hue_of(report->b, &sb);
    bool    has_a = report->art && sa >= MUSIC_ART_SATURATION && music_top(report->a) >= MUSIC_ART_VALUE;
    bool    has_b = report->art && sb >= MUSIC_ART_SATURATION && music_top(report->b) >= MUSIC_ART_VALUE;
    if (!has_a && !has_b) {
        ha = MUSIC_GOLD_HUE, hb = MUSIC_VIOLET_HUE, sa = sb = 255;
    } else if (!has_a) {
        ha = hb - MUSIC_ACCENT, sa = sb;
    } else if (!has_b) {
        hb = ha + MUSIC_ACCENT, sb = sa;
    }
    int8_t  turn = (int8_t)(hb - ha);
    uint8_t mid  = ha + turn / 2 + (turn > -MUSIC_CLOSE && turn < MUSIC_CLOSE ? MUSIC_ACCENT : 0);
    look->bass   = music_tone(ha, sa);
    look->mid    = music_tone(mid, (sa + sb) / 2);
    look->treble = music_tone(hb, sb);
}

/* Mixes two colours, keeping the brightness between theirs, which a plain mix of two hues loses. */
static inline rgb_t music_blend(rgb_t from, rgb_t to, uint8_t amount) {
    rgb_t   mixed = music_mix_rgb(from, to, amount);
    uint8_t want = music_mix(music_top(from), music_top(to), amount), have = music_top(mixed);
    return have ? (rgb_t){mixed.r * want / have, mixed.g * want / have, mixed.b * want / have} : mixed;
}

/* The palette's colour `across` the board. */
static inline rgb_t music_across(const music_look_t *look, uint8_t across) {
    uint8_t t = across <= MUSIC_END ? 0 : across >= 255 - MUSIC_END ? 255 : (across - MUSIC_END) * 255 / (255 - 2 * MUSIC_END);
    return t < 128 ? music_blend(look->bass, look->mid, t * 2) : music_blend(look->mid, look->treble, (t - 128) * 255 / 127);
}

/*
 * Where an LED at QMK point `x`, `y` sits on a board whose points span
 * `min_x` to `max_x` and `min_y` to `max_y`, its key `key` units tall and
 * `wide` units wide.
 */
static inline music_spot_t music_spot(uint8_t x, uint8_t y, uint8_t min_x, uint8_t max_x, uint8_t min_y, uint8_t max_y, uint8_t key, uint8_t wide) {
    uint16_t tall = max_y - min_y + key, from_bottom = max_y - y;
    return (music_spot_t){
        .across = max_x > min_x ? (x - min_x) * 255U / (max_x - min_x) : 0,
        .wide   = max_x > min_x ? wide * 255U / (max_x - min_x) : 255,
        .low    = from_bottom * 255U / tall,
        .high   = (from_bottom + key) * 255U / tall,
    };
}

static inline void music_init(music_t *music) {
    *music = (music_t){0};
}

/* How high band `i` stands for the last two reports, before it rises or falls there. */
static inline uint8_t music_target(const music_t *music, uint8_t i) {
    const uint8_t *now = music->heard[0], *before = music->heard[1];
    uint8_t        here  = now[i] < before[i] ? now[i] : before[i];
    uint8_t        left  = i ? (now[i - 1] < before[i - 1] ? now[i - 1] : before[i - 1]) : here;
    uint8_t        right = i < MUSIC_BANDS - 1 ? (now[i + 1] < before[i + 1] ? now[i + 1] : before[i + 1]) : here;
    uint16_t       blended = (here * (8 - 2 * MUSIC_SPREAD) + (left + right) * MUSIC_SPREAD) / 8;
    return blended * blended / 255;
}

/*
 * Moves on to the frame at `now`, with the host's latest report, or NULL if
 * none came since the host configured the board. Returns whether music is
 * playing.
 */
static inline bool music_frame(music_t *music, const music_report_t *report, uint32_t now) {
    bool         playing = report && report->playing && now - report->at <= MUSIC_TIMEOUT_MS;
    music_look_t target  = music->to;
    target.on            = playing ? 255 : 0;
    if (playing) {
        music_palette(report, &target);
    }
    if (!music_same(target, music->to)) {
        /* From stock, the music fades in in its new colours. */
        music->from    = music->shown.on ? music->shown : target;
        music->from.on = music->shown.on;
        music->to      = target;
        music->at      = now;
    }
    uint32_t since  = now - music->at;
    uint8_t  amount = since >= MUSIC_FADE_MS ? 255 : since * 255 / MUSIC_FADE_MS;
    music->shown    = (music_look_t){
        .on     = music_mix(music->from.on, music->to.on, amount),
        .bass   = music_mix_rgb(music->from.bass, music->to.bass, amount),
        .mid    = music_mix_rgb(music->from.mid, music->to.mid, amount),
        .treble = music_mix_rgb(music->from.treble, music->to.treble, amount),
    };

    /* Stopping fades out the contour as it stands, and starting again rises from nothing. */
    if (!playing) {
        music->hearing = false;
        return false;
    }
    if (!music->hearing) {
        memset(music->heard, 0, sizeof music->heard);
        memset(music->level, 0, sizeof music->level);
        music->now = now;
    }
    if (!music->hearing || report->at != music->heard_at) {
        memmove(music->heard[1], music->heard[0], MUSIC_BANDS);
        memcpy(music->heard[0], report->bands, MUSIC_BANDS);
        music->hearing  = true;
        music->heard_at = report->at;
    }

    uint32_t elapsed = now - music->now;
    elapsed          = elapsed > 1000 ? 1000 : elapsed;
    music->now       = now;
    uint32_t rise = elapsed * MUSIC_RISE * 256 / 1000, fall = elapsed * MUSIC_FALL * 256 / 1000;
    for (uint8_t i = 0; i < MUSIC_BANDS; i++) {
        uint16_t height = music_target(music, i) << 8, level = music->level[i];
        if (height > level) {
            music->level[i] = height - level > rise ? level + rise : height;
        } else {
            music->level[i] = level - height > fall ? level - fall : height;
        }
    }
    uint16_t slope = MUSIC_SLOPE << 8;
    for (uint8_t i = 1; i < MUSIC_BANDS; i++) {
        if (music->level[i - 1] > slope && music->level[i] < music->level[i - 1] - slope) {
            music->level[i] = music->level[i - 1] - slope;
        }
    }
    for (uint8_t i = MUSIC_BANDS - 1; i > 0; i--) {
        if (music->level[i] > slope && music->level[i - 1] < music->level[i] - slope) {
            music->level[i - 1] = music->level[i] - slope;
        }
    }
    return playing;
}

/* How high the contour through heights by band stands at `place` across the board. */
static inline uint8_t music_contour(const uint16_t level[MUSIC_BANDS], int16_t place) {
    if (place <= 0) {
        return level[0] >> 8;
    }
    if (place >= 255) {
        return level[MUSIC_BANDS - 1] >> 8;
    }
    uint16_t scaled = place * (MUSIC_BANDS - 1);
    uint8_t  i = scaled / 255, part = scaled - i * 255;
    return ((level[i] >> 8) * (255 - part) + (level[i + 1] >> 8) * part) / 255;
}

/* The highest the contour stands within the span of the key at `spot`. */
static inline uint8_t music_at(const uint16_t level[MUSIC_BANDS], music_spot_t spot) {
    int16_t lo = spot.across - spot.wide / 2, hi = spot.across + spot.wide / 2;
    uint8_t best = music_contour(level, lo), edge = music_contour(level, hi);
    best         = edge > best ? edge : best;
    for (uint8_t i = 0; i < MUSIC_BANDS; i++) {
        int16_t place = i * 255 / (MUSIC_BANDS - 1);
        if (place > lo && place < hi && level[i] >> 8 > best) {
            best = level[i] >> 8;
        }
    }
    return best;
}

/* How far a height reaches into the key at `spot`, 0 to 255. */
static inline uint8_t music_fill(music_spot_t spot, uint8_t height) {
    if (height <= spot.low) {
        return 0;
    }
    if (height >= spot.high) {
        return 255;
    }
    return (height - spot.low) * 255U / (spot.high - spot.low);
}

/* An LED at `spot` this frame, over the noise's colour `rgb`. */
static inline rgb_t music_colour(const music_t *music, music_spot_t spot, rgb_t rgb) {
    uint8_t on = music->shown.on;
    if (!on) {
        return rgb;
    }
    uint8_t height = music_at(music->level, spot), fill = music_fill(spot, height);
    /* The key the contour ends in is lifted, less as the contour rises through the key above. */
    uint8_t tall = spot.high - spot.low, over = height > spot.high ? height - spot.high : 0;
    uint8_t edge = over < tall ? 255 - over * 255 / tall : 0;
    rgb_t   tone = music_mix_rgb(music_across(&music->shown, spot.across), (rgb_t){255, 255, 255}, MUSIC_EDGE_WHITE * edge / 255);
    return music_mix_rgb(rgb, music_scale(tone, fill), on);
}
