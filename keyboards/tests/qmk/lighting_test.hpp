#pragma once

#include <array>
#include <cstdio>
#include <cstdlib>
#include <ostream>
#include <vector>

#include "keymap_test.hpp"

extern "C" {
#include "lighting.h"
#include "reveal.h"
#include "rgb_matrix.h"

void advance_time(uint32_t ms);
void set_time(uint32_t t);
void last_matrix_activity_trigger(void);
}

typedef std::array<rgb_t, RGB_MATRIX_LED_COUNT> Frame;

// Stands in for the LED driver: the last frame flushed to it, every frame
// while `recording`, and how often it was started. A split half's driver
// numbers its own LEDs from 0, so `driver_offset` is its first LED.
static Frame              shadow;
static Frame              flushed;
static bool               recording;
static std::vector<Frame> recorded;
static int                driver_inits;
static int                driver_offset;
static int                flushes;

static void fake_led_init(void) {
    driver_inits++;
}

static void fake_led_set(int index, uint8_t r, uint8_t g, uint8_t b) {
    shadow[index + driver_offset] = {r, g, b};
}

static void fake_led_set_all(uint8_t r, uint8_t g, uint8_t b) {
    shadow.fill({r, g, b});
}

static void fake_led_flush(void) {
    flushes++;
    flushed = shadow;
    if (recording) {
        recorded.push_back(shadow);
    }
}

extern "C" const rgb_matrix_driver_t rgb_matrix_driver = {
    .init          = fake_led_init,
    .set_color     = fake_led_set,
    .set_color_all = fake_led_set_all,
    .flush         = fake_led_flush,
};

static bool operator==(rgb_t a, rgb_t b) {
    return a.r == b.r && a.g == b.g && a.b == b.b;
}

static std::ostream& operator<<(std::ostream& os, rgb_t c) {
    char hex[8];
    snprintf(hex, sizeof hex, "#%02X%02X%02X", c.r, c.g, c.b);
    return os << hex;
}

static bool near(rgb_t a, rgb_t b, int tolerance) {
    return abs(a.r - b.r) <= tolerance && abs(a.g - b.g) <= tolerance && abs(a.b - b.b) <= tolerance;
}

static constexpr rgb_t black{0, 0, 0};

// Runs the effect and its frames, from the board's keymap.c and lighting hooks.
class LightingTest : public KeymapTest {
   protected:
    static constexpr int frame_ms = RGB_MATRIX_LED_FLUSH_LIMIT;

    // Each test starts at time 0 with fresh input, and the effect restarted,
    // unless this is the first frame since power-on.
    void SetUp() override {
        KeymapTest::SetUp();
        recording = false;
        recorded.clear();
        rgb_matrix_set_suspend_state(false);
        last_matrix_activity_trigger();
        if (!cold()) {
            restart();
        }
    }

    // Restarts the effect, which restarts the noise from the same point, and
    // returns the first frame.
    Frame restart() {
        rgb_matrix_disable_noeeprom();
        idle_for(3 * frame_ms);
        rgb_matrix_enable_noeeprom();
        idle_for(3 * frame_ms);
        return flushed;
    }

    Frame after(unsigned ms) {
        idle_for(ms);
        return flushed;
    }

    uint8_t led(KeymapKey key) {
        uint8_t i = g_led_config.matrix_co[key.position.row][key.position.col];
        EXPECT_NE(i, NO_LED) << get_keycode_string(key.code) << " has no LED";
        return i;
    }

    // Scans until a frame has gone to the LEDs, so the next one has not started.
    void next_frame() {
        int seen = flushes;
        for (int ms = 0; ms < 100 && flushes == seen; ms++) {
            run_one_scan_loop();
        }
    }

    // Lets a reveal in progress finish.
    void finish_reveal() {
        uint16_t elapsed;
        if (lighting_reveal_elapsed(&elapsed) && elapsed < reveal_ms()) {
            idle_for(reveal_ms() - elapsed + 3 * frame_ms);
        }
    }

    static unsigned reveal_ms() {
        return RGB_MATRIX_LED_COUNT * REVEAL_STEP_MS;
    }

    // Whether the effect has not started since the test binary did, so the
    // next frames are a cold start's.
    static bool cold() {
        uint16_t elapsed;
        return !lighting_reveal_elapsed(&elapsed);
    }

    // Records `ms` of frames and checks they are a reveal of the LEDs in
    // `leds` that started as the recording did: dark at first, then one more
    // LED every REVEAL_STEP_MS, each in its own step, until all are lit, with
    // no LED going dark again. `leds` are the LEDs this half draws.
    void expect_reveal(const std::vector<uint8_t>& leds) {
        recorded.clear();
        recording = true;
        idle_for(reveal_ms() + 3 * frame_ms);
        recording = false;
        ASSERT_GT(recorded.size(), 20u);
        std::vector<int> lit_in(RGB_MATRIX_LED_COUNT, -1);
        size_t           previous = 0;
        for (size_t f = 0; f < recorded.size(); f++) {
            size_t lit = 0;
            for (uint8_t i : leds) {
                if (!(recorded[f][i] == black)) {
                    lit++;
                    if (lit_in[i] < 0) {
                        lit_in[i] = f;
                    }
                } else {
                    ASSERT_LT(lit_in[i], 0) << "LED " << +i << " went dark again at frame " << f;
                }
            }
            ASSERT_LE(lit, previous + 1) << "more than one LED came on at frame " << f;
            previous = lit;
        }
        EXPECT_TRUE(recorded.front() == Frame{}) << "the reveal does not start dark";
        EXPECT_EQ(previous, leds.size()) << "the reveal did not light every LED";
    }
};
