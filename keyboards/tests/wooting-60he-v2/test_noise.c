#include <stdio.h>

#include "noise.h"

/*
 * Reference values from the stock 2.13.1 routines themselves, run in an
 * emulator: the blend amount for every matrix position, a digest of many
 * frames, the colours, and the phase after a frame. Phase 1961755 is a frame read back from a keyboard
 * running the profile.
 */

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

static const struct {
    uint32_t phase;
    uint8_t  scale;
    uint8_t  amount[6][14];
} fields[] = {
    {0, 30, {
        {128, 128, 125, 115, 104, 109, 139, 184, 220, 224, 190, 146, 124, 131},
        {185, 180, 167, 149, 134, 138, 164, 197, 217, 205, 158, 102, 71, 77},
        {216, 207, 188, 167, 152, 154, 172, 190, 193, 168, 119, 65, 34, 40},
        {216, 203, 182, 161, 150, 156, 170, 181, 174, 143, 96, 50, 24, 30},
        {193, 179, 157, 138, 133, 144, 162, 175, 170, 141, 98, 60, 41, 49},
        {157, 147, 130, 111, 105, 118, 144, 165, 165, 140, 105, 80, 73, 80},
    }},
    {1961755, 30, {
        {204, 242, 245, 218, 161, 88, 34, 27, 66, 127, 177, 188, 156, 121},
        {205, 228, 229, 208, 159, 93, 44, 37, 72, 127, 173, 187, 168, 146},
        {174, 185, 187, 177, 149, 104, 68, 62, 88, 129, 162, 177, 174, 165},
        {140, 142, 144, 143, 133, 112, 95, 97, 116, 140, 158, 176, 189, 191},
        {139, 136, 131, 123, 114, 110, 114, 131, 153, 166, 174, 192, 216, 225},
        {173, 176, 163, 133, 105, 100, 121, 157, 189, 201, 204, 217, 239, 248},
    }},
    {4294967271, 30, {
        {128, 111, 128, 165, 188, 184, 162, 141, 131, 129, 130, 129, 120, 90},
        {151, 140, 155, 181, 195, 187, 168, 158, 165, 177, 181, 176, 157, 122},
        {145, 150, 170, 195, 207, 198, 182, 179, 198, 222, 231, 222, 194, 154},
        {119, 142, 171, 198, 212, 205, 188, 186, 208, 238, 251, 239, 206, 163},
        {98, 130, 163, 189, 204, 195, 169, 155, 171, 202, 222, 217, 187, 146},
        {99, 129, 156, 174, 182, 162, 120, 90, 98, 131, 162, 171, 155, 129},
    }},
    {2654435769, 255, {
        {177, 99, 151, 102, 47, 132, 90, 146, 112, 104, 103, 109, 116, 151},
        {90, 134, 116, 106, 151, 146, 78, 30, 187, 125, 48, 153, 66, 38},
        {132, 69, 143, 221, 168, 122, 208, 188, 98, 161, 104, 118, 157, 105},
        {184, 85, 138, 106, 176, 109, 85, 101, 35, 90, 58, 129, 167, 204},
        {27, 104, 103, 103, 33, 103, 93, 104, 206, 157, 156, 120, 187, 198},
        {38, 101, 61, 99, 147, 142, 47, 86, 108, 48, 180, 31, 27, 86},
    }},
    {123456789, 1, {
        {207, 207, 207, 207, 207, 207, 207, 207, 207, 207, 206, 206, 206, 206},
        {209, 209, 209, 209, 209, 209, 209, 208, 208, 208, 208, 208, 208, 208},
        {210, 210, 210, 210, 210, 210, 210, 210, 210, 210, 210, 210, 209, 209},
        {212, 212, 212, 212, 212, 212, 212, 212, 212, 212, 211, 211, 211, 211},
        {214, 214, 214, 214, 214, 214, 214, 213, 213, 213, 213, 213, 213, 213},
        {215, 215, 215, 215, 215, 215, 215, 215, 215, 215, 215, 215, 214, 214},
    }},
};

static void test_fields(void) {
    for (unsigned f = 0; f < sizeof fields / sizeof fields[0]; f++) {
        for (uint8_t row = 0; row < 6; row++) {
            for (uint8_t col = 0; col < 14; col++) {
                uint8_t got = noise_amount(fields[f].phase, row, col, fields[f].scale);
                CHECK(got == fields[f].amount[row][col], "phase %u scale %u at %u,%u: amount %u, stock %u", fields[f].phase,
                      fields[f].scale, row, col, got, fields[f].amount[row][col]);
            }
        }
    }
}

/* FNV-1a over 4000 consecutive frames of the profile, then 1000 phases and scales from an LCG. */
static void test_digest(void) {
    uint32_t hash = 2166136261U, x = 1;
    for (uint32_t frame = 0; frame < 5000; frame++) {
        uint32_t phase = frame * 25;
        uint8_t  scale = NOISE_SCALE;
        if (frame >= 4000) {
            x     = x * 1664525U + 1013904223U;
            phase = x;
            scale = x >> 24;
        }
        for (uint8_t row = 0; row < 6; row++) {
            for (uint8_t col = 0; col < 14; col++) {
                hash = (hash ^ noise_amount(phase, row, col, scale)) * 16777619U;
            }
        }
    }
    CHECK(hash == 0x37CEBC54U, "digest %08X", hash);
}

static int same(rgb_t a, rgb_t b) {
    return a.r == b.r && a.g == b.g && a.b == b.b;
}

static void test_colours(void) {
    static const struct {
        uint16_t color;
        rgb_t    rgb;
    } widened[] = {
        {0x0000, {0, 0, 0}},       {0xFFFF, {255, 255, 255}}, {0x0821, {15, 7, 15}}, {NOISE_GOLD, {255, 227, 0}},
        {NOISE_VIOLET, {127, 0, 255}}, {0xF800, {255, 0, 0}}, {0x07E0, {0, 255, 0}}, {0x001F, {0, 0, 255}},
    };
    for (unsigned i = 0; i < sizeof widened / sizeof widened[0]; i++) {
        rgb_t got = noise_rgb565(widened[i].color);
        CHECK(same(got, widened[i].rgb), "%04X widens to %u,%u,%u", widened[i].color, got.r, got.g, got.b);
    }

    static const struct {
        uint8_t amount;
        rgb_t   rgb;
    } blends[] = {
        {0, {255, 227, 0}}, {1, {253, 225, 0}}, {127, {190, 113, 126}}, {128, {190, 112, 127}}, {254, {127, 0, 253}}, {255, {127, 0, 255}},
    };
    rgb_t gold = noise_rgb565(NOISE_GOLD), violet = noise_rgb565(NOISE_VIOLET);
    for (unsigned i = 0; i < sizeof blends / sizeof blends[0]; i++) {
        rgb_t got = noise_blend(gold, violet, blends[i].amount);
        CHECK(same(got, blends[i].rgb), "blend %u is %u,%u,%u", blends[i].amount, got.r, got.g, got.b);
    }

    static const rgb_t row3[14] = {
        {184, 101, 139}, {183, 100, 141}, {182, 98, 143}, {182, 99, 142}, {187, 108, 132}, {198, 126, 111}, {206, 141, 94}, {205, 140, 96}, {196, 123, 115}, {184, 101, 139}, {175, 86, 157}, {166, 70, 175}, {159, 58, 188}, {158, 56, 190},
    };
    for (uint8_t col = 0; col < 14; col++) {
        rgb_t got = noise_blend(gold, violet, noise_amount(1961755, 3, col, NOISE_SCALE));
        CHECK(same(got, row3[col]), "row 3 column %u is %u,%u,%u", col, got.r, got.g, got.b);
    }
}

static void test_advance(void) {
    static const struct {
        uint32_t phase;
        uint16_t elapsed;
        uint8_t  speed;
        uint32_t next;
    } frames[] = {
        {0, 16, NOISE_SPEED, 25}, {1961755, 16, NOISE_SPEED, 1961780}, {0xFFFFFFF0, 16, NOISE_SPEED, 9},
        {0, 17, NOISE_SPEED, 26}, {0, 65535, 255, 522232},             {7, 1, 31, 7},
    };
    for (unsigned i = 0; i < sizeof frames / sizeof frames[0]; i++) {
        uint32_t got = noise_advance(frames[i].phase, frames[i].elapsed, frames[i].speed);
        CHECK(got == frames[i].next, "%u after %u ms at speed %u: %u, stock %u", frames[i].phase, frames[i].elapsed, frames[i].speed, got,
              frames[i].next);
    }
}

int main(void) {
    test_fields();
    test_digest();
    test_colours();
    test_advance();
    printf(failures ? "noise: %d FAILED\n" : "noise: all passed\n", failures);
    return failures != 0;
}
