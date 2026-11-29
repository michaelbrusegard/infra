#include <algorithm>
#include <array>
#include <set>

#include "../lighting_test.hpp"

extern "C" {
#include "fn_lighting.h"
#include "noise.h"
#include "physical.h"
#include "rgb.h"
#include "stock_rgb.h"
}

static bool gaming;

extern "C" bool wooting_usb_gaming(void) {
    return gaming;
}

// The brightness level the driver was last given.
static uint8_t level;

extern "C" void wooting_rgb_level(uint8_t next) {
    level = next;
}

// Stands in for matrix.c's keys before Rappy Snappy: the test matrix, plus
// keys held back from it, sampled every loop as matrix.c does every scan.
static matrix_row_t held_back[MATRIX_ROWS], physical_seen[MATRIX_ROWS], physical_new[MATRIX_ROWS];

static matrix_row_t physical_row(uint8_t row) {
    return matrix_get_row(row) | held_back[row];
}

extern "C" void housekeeping_task_kb(void) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        physical_new[row] |= physical_row(row) & ~physical_seen[row];
        physical_seen[row] = physical_row(row);
    }
}

extern "C" bool wooting_physical_down(void) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        if (physical_seen[row]) {
            return true;
        }
    }
    return false;
}

extern "C" void wooting_physical_presses(matrix_row_t presses[MATRIX_ROWS]) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        presses[row] |= physical_new[row];
        physical_new[row] = 0;
    }
}

class Wooting : public LightingTest {
   protected:
    void SetUp() override {
        gaming = false;
        LightingTest::SetUp();
    }

    std::vector<KeymapKey> fns() {
        std::vector<KeymapKey> found = keys(SAFE_RANGE);
        EXPECT_EQ(found.size(), 2u);
        return found;
    }

    KeymapKey caps() {
        return at(3, 0);
    }
};

class Reveal : public Wooting {
   protected:
    std::vector<uint8_t> all() {
        std::vector<uint8_t> leds(RGB_MATRIX_LED_COUNT);
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            leds[i] = i;
        }
        return leds;
    }
};

// gtest runs this suite first, so its frames are the first since the board powered on.
TEST_F(Reveal, AColdStartRevealsTheLightsOneKeyAtATime) {
    if (!cold()) {
        GTEST_SKIP() << "the effect already ran in this test binary, so this is not a cold start";
    }
    expect_reveal(all());
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        EXPECT_FALSE(flushed[i] == black) << "LED " << +i;
    }
}

TEST_F(Reveal, WakingDoesNotRevealAgain) {
    restart();
    finish_reveal();
    rgb_matrix_set_suspend_state(true);
    idle_for(1000);
    rgb_matrix_set_suspend_state(false);
    Frame woke = after(3 * frame_ms);
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        EXPECT_FALSE(woke[i] == black) << "LED " << +i << " is dark after waking";
    }
}

TEST_F(Reveal, TheOrderIsScatteredAndTheSameEveryTime) {
    std::vector<std::vector<uint8_t>> orders;
    for (int run = 0; run < 2; run++) {
        next_frame();
        lighting_reveal_from(0);
        expect_reveal(all());
        std::vector<uint8_t> order;
        for (const Frame& frame : recorded) {
            for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
                if (!(frame[i] == black) && std::find(order.begin(), order.end(), i) == order.end()) {
                    order.push_back(i);
                }
            }
        }
        orders.push_back(order);
    }
    EXPECT_EQ(orders[0], orders[1]);
    int in_sequence = 0;
    for (size_t k = 1; k < orders[0].size(); k++) {
        in_sequence += orders[0][k] == orders[0][k - 1] + 1;
    }
    EXPECT_LT(in_sequence, 6) << "the reveal runs along the LEDs instead of scattering";
}

TEST_F(Reveal, FnShowsItsWholePaletteDuringTheReveal) {
    lighting_reveal_from(0);
    press(fns()[0]);
    Frame held = after(3 * frame_ms);
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            uint8_t i = g_led_config.matrix_co[row][col];
            if (i != NO_LED) {
                EXPECT_EQ(held[i], fn_lighting[row][col]) << "row " << +row << " col " << +col;
            }
        }
    }
    release(fns()[0]);
    Frame released = after(3 * frame_ms);
    int   dark     = 0;
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        dark += released[i] == black;
    }
    EXPECT_GT(dark, RGB_MATRIX_LED_COUNT / 2) << "the reveal did not carry on after Fn";
    finish_reveal();
}

TEST_F(Wooting, BaseModifiers) {
    EXPECT_KEYCODE_EQ(base(4, 0), KC_LSFT);
    EXPECT_KEYCODE_EQ(base(4, 13), KC_RSFT);
    EXPECT_KEYCODE_EQ(base(5, 0), KC_LCTL);
    EXPECT_KEYCODE_EQ(base(5, 1), KC_LALT);
    EXPECT_KEYCODE_EQ(base(5, 2), KC_LGUI);
    EXPECT_KEYCODE_EQ(base(5, 10), KC_RGUI);
    EXPECT_KEYCODE_EQ(base(5, 11), KC_RALT);
    EXPECT_KEYCODE_EQ(base(5, 12), KC_RCTL);
}

TEST_F(Wooting, FnLayer) {
    for (const KeymapKey& fn : fns()) {
        expect_fn(fn, KC_ESC, KC_GRV);
        expect_chord({fn, caps()}, {{KC_GRV}, {}});
        expect_fn(fn, KC_BSPC, KC_DEL);
        expect_fn(fn, KC_H, KC_LEFT);
        expect_fn(fn, KC_J, KC_DOWN);
        expect_fn(fn, KC_K, KC_UP);
        expect_fn(fn, KC_L, KC_RIGHT);
    }
    EXPECT_EQ(keys(KC_BSPC).size(), 2u);
}

TEST_F(Wooting, FnPassesHomeRowAndModifiersThrough) {
    for (const KeymapKey& fn : fns()) {
        for (uint8_t code : {KC_A, KC_S, KC_D, KC_F}) {
            expect_fn(fn, code, code);
        }
        expect_mods_pass_through_fn(fn, KC_H, KC_LEFT);
    }
}

TEST_F(Wooting, BothFnKeysHoldTheLayerUntilTheLastRelease) {
    std::vector<KeymapKey> fn = fns();
    KeymapKey              h  = key(KC_H);
    for (bool first_released_first : {true, false}) {
        SCOPED_TRACE(first_released_first ? "release in press order" : "release in reverse order");
        KeymapKey first  = first_released_first ? fn[0] : fn[1];
        KeymapKey second = first_released_first ? fn[1] : fn[0];
        expect_reports({{KC_LEFT}, {}, {KC_LEFT}, {}, {KC_H}, {}});
        press(fn[0]);
        press(fn[1]);
        tap(h);
        release(first);
        tap(h);
        release(second);
        tap(h);
        VERIFY_AND_CLEAR(driver);
    }
}

TEST_F(Wooting, CapsIsEscapeUnlessGaming) {
    expect_chord({caps()}, {{KC_ESC}, {}});
    gaming = true;
    expect_chord({caps()}, {{KC_CAPS}, {}});
    for (const KeymapKey& fn : fns()) {
        expect_chord({fn, caps()}, {{KC_GRV}, {}});
    }
}

TEST_F(Wooting, CapsReleasesWhatItPressedAcrossAGamingToggle) {
    for (bool from : {false, true}) {
        gaming = from;
        expect_reports({{(uint8_t)(from ? KC_CAPS : KC_ESC)}, {}});
        press(caps());
        gaming = !from;
        release(caps());
        idle_for(10);
        VERIFY_AND_CLEAR(driver);
    }
}

// Profile 0's colours from the stock 2.13.1 firmware, widened from RGB565.
static constexpr rgb_t gold{0xFF, 0xE3, 0x00}, violet{0x7F, 0x00, 0xFF};
static constexpr rgb_t white{0xFF, 0xFF, 0xFF}, cyan{0x00, 0xFF, 0xFF};
// Stock takes one off a trail every this many ms.
static constexpr int white_speed = 8, cyan_speed = 4;
static constexpr unsigned TRAIL_WHITE_MS = 250 * white_speed;
// Stock's idle minutes are 61 s.
static constexpr uint32_t dim_ms = 5 * 61000, off_ms = 10 * 61000;

// A stock trail at `level` over `under`: the colour down to level 99, then
// fading into the frame buffer's copy of `under`, whose red is white balanced.
static rgb_t stock_over(rgb_t under, rgb_t colour, int trail) {
    if (trail <= 0) {
        return under;
    }
    int strength = trail * 255 / 250;
    if (strength >= 100) {
        return colour;
    }
    int  keep = (100 - strength) * 255 / 100;
    auto mix  = [&](int u, int c) { return (uint8_t)(((u - c) * keep + (c << 8)) >> 8); };
    return {mix(stock_rgb_red(under.r), colour.r), mix(under.g, colour.g), mix(under.b, colour.b)};
}

// Both trails `ms` after the frame that first showed the press.
static rgb_t stock_trail(rgb_t base, int ms) {
    ms = std::max(ms, 0);
    return stock_over(stock_over(base, white, 250 - ms / white_speed), cyan, 250 - ms / cyan_speed);
}

TEST(StockPwm, MatchesTheStockFlush) {
    // The stock application's frame buffer bytes and what its flush sent for
    // them, run in an emulator, at full brightness, the dimmed factor 127 and
    // half the brightness setting.
    const uint8_t values[] = {0, 1, 2, 18, 100, 127, 200, 232, 255};
    const struct {
        uint8_t level, pwm[9];
    } stock[] = {
        {255, {0, 0, 2, 3, 29, 49, 129, 196, 255}},
        {127, {0, 0, 0, 0, 5, 9, 24, 37, 49}},
        {128, {0, 0, 0, 0, 5, 9, 25, 38, 50}},
        {0, {0, 0, 0, 0, 0, 0, 0, 0, 0}},
    };
    for (const auto& row : stock) {
        for (int i = 0; i < 9; i++) {
            EXPECT_EQ(stock_rgb_pwm(values[i], row.level), row.pwm[i]) << "value " << +values[i] << " at level " << +row.level;
        }
    }
    const uint8_t reds[] = {0, 1, 10, 100, 127, 128, 200, 254, 255}, stored[] = {0, 1, 9, 91, 116, 116, 182, 231, 232};
    for (int i = 0; i < 9; i++) {
        EXPECT_EQ(stock_rgb_red(reds[i]), stored[i]) << "red " << +reds[i];
    }
}

TEST(LedPwm, IsStockPwmScaledToThePowerLimit) {
    // Every board scales stock's PWM after the gamma curve, so brightness and
    // idle fades follow the curve and no channel gets more than 220 of 255 here.
    EXPECT_EQ(LIGHTING_POWER_LIMIT, 220);
    for (int level = 0; level < 256; level++) {
        for (int value = 0; value < 256; value++) {
            uint8_t pwm[3];
            lighting_pwm(pwm, value, value, value, level);
            ASSERT_EQ(pwm[0], stock_rgb_pwm(stock_rgb_red(value), level) * LIGHTING_POWER_LIMIT / 255) << "red " << value << " at level " << level;
            ASSERT_EQ(pwm[1], stock_rgb_pwm(value, level) * LIGHTING_POWER_LIMIT / 255) << "green " << value << " at level " << level;
            ASSERT_EQ(pwm[2], pwm[1]) << "blue " << value << " at level " << level;
        }
    }
    uint8_t white[3], dimmed[3];
    lighting_pwm(white, 255, 255, 255, 255);
    lighting_pwm(dimmed, 255, 255, 255, 127);
    EXPECT_EQ((rgb_t{white[0], white[1], white[2]}), (rgb_t{169, 220, 220}));
    EXPECT_EQ((rgb_t{dimmed[0], dimmed[1], dimmed[2]}), (rgb_t{31, 42, 42}));
}

TEST(LedPwm, IsBlackForEveryColourWhereTheCurveTakesTheLevelTo0) {
    // The effect sends black at these levels instead of working out colours.
    int dark = 0;
    for (int level = 0; level < 256; level++) {
        if (stock_rgb_gamma[level] != 0) {
            continue;
        }
        dark++;
        for (int value = 0; value < 256; value++) {
            uint8_t pwm[3];
            lighting_pwm(pwm, value, value, value, level);
            ASSERT_EQ(pwm[0] | pwm[1] | pwm[2], 0) << "value " << value << " at level " << level;
        }
    }
    EXPECT_EQ(dark, 2) << "levels 0 and 1";
}

class Lighting : public Wooting {
   protected:
    void SetUp() override {
        Wooting::SetUp();
        eeconfig_update_rgb_matrix_default();
        memset(held_back, 0, sizeof held_back);
        last_matrix_activity_trigger();
        restart(rgb_matrix_get_speed());
        finish_reveal();
    }

    // A key down that Rappy Snappy keeps from QMK, or lets go of.
    void hold_back(KeymapKey key, bool down) {
        matrix_row_t bit = (matrix_row_t)1 << key.position.col;
        held_back[key.position.row] = down ? held_back[key.position.row] | bit : held_back[key.position.row] & ~bit;
    }

    // Restarts the effect at `speed`, which restarts the noise from the same
    // point, and returns the first frame. At speed 0 the noise holds still,
    // so this frame is what every later one shows without trails.
    Frame restart(uint8_t speed) {
        rgb_matrix_set_speed_noeeprom(speed);
        return LightingTest::restart();
    }

    // A key pressed `ms` ago shows its trails over `base`. The first frame
    // after the press shows it, and the frame on show was rendered up to two
    // frames ago, so its age is a range.
    testing::AssertionResult shows_trail(rgb_t actual, rgb_t base, unsigned ms) {
        rgb_t newest = stock_trail(base, ms - 3 * (frame_ms + 2)), oldest = stock_trail(base, ms + white_speed);
        auto  within = [](uint8_t c, uint8_t a, uint8_t b) { return c + 1 >= std::min(a, b) && c <= std::max(a, b) + 1; };
        if (within(actual.r, newest.r, oldest.r) && within(actual.g, newest.g, oldest.g) && within(actual.b, newest.b, oldest.b)) {
            return testing::AssertionSuccess();
        }
        return testing::AssertionFailure() << actual << " is not between " << newest << " and " << oldest << ", the trail " << ms << " ms after a press over " << base;
    }

    // Every LED but those in `lit` shows `base`.
    testing::AssertionResult unlit_except(const Frame& actual, const Frame& base, std::initializer_list<uint8_t> lit = {}) {
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            if (std::find(lit.begin(), lit.end(), i) == lit.end() && !(actual[i] == base[i])) {
                return testing::AssertionFailure() << "LED " << +i << " is " << actual[i] << ", not " << base[i];
            }
        }
        return testing::AssertionSuccess();
    }

    // Consecutive recorded frames, after the first `skip`, differ by at most
    // `step` in any channel.
    void expect_smooth(size_t skip, int step) {
        ASSERT_GT(recorded.size(), skip + 10);
        for (size_t f = skip + 1; f < recorded.size(); f++) {
            for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
                ASSERT_TRUE(near(recorded[f - 1][i], recorded[f][i], step)) << "LED " << +i << " jumps from " << recorded[f - 1][i] << " to " << recorded[f][i] << " at frame " << f;
            }
        }
    }

    // Idles until `ms` since the last input, without scanning in between.
    void idle_until(uint32_t ms) {
        advance_time(ms - last_input_activity_elapsed());
    }
};

TEST_F(Lighting, StartsAsTheNoiseAtFullBrightness) {
    EXPECT_TRUE(rgb_matrix_is_enabled());
    EXPECT_EQ(rgb_matrix_get_mode(), RGB_MATRIX_CUSTOM_NOISE_TRAILS);
    EXPECT_EQ(RGB_MATRIX_MAXIMUM_BRIGHTNESS, 255);
    EXPECT_EQ(rgb_matrix_get_val(), 255);
    EXPECT_EQ(rgb_matrix_get_speed(), 50);
    EXPECT_EQ(level, 255);
}

TEST_F(Lighting, NoiseMovesBetweenTheTwoColours) {
    recording = true;
    idle_for(20000);
    ASSERT_GT(recorded.size(), 1000u);
    std::set<uint8_t> amounts;
    for (const Frame& frame : recorded) {
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            // Violet's blue rises as gold's falls, so blue is how far along it is.
            uint8_t a = frame[i].b, rest = 255 - a;
            rgb_t   blend{(uint8_t)((violet.r * a + gold.r * rest) >> 8), (uint8_t)((gold.g * rest) >> 8), (uint8_t)((violet.b * a) >> 8)};
            ASSERT_PRED3(near, frame[i], blend, 2) << "LED " << +i;
            amounts.insert(a);
        }
    }
    EXPECT_GT(amounts.size(), 64u) << "the keys show few shades between the colours";
    EXPECT_FALSE(recorded.front() == recorded.back()) << "the noise does not move";
}

TEST_F(Lighting, BrightnessIsTheDriversLevel) {
    Frame base = restart(0);
    hsv_t hsv  = rgb_matrix_get_hsv();
    rgb_matrix_sethsv_noeeprom(hsv.h, hsv.s, 128);
    EXPECT_TRUE(unlit_except(after(3 * frame_ms), base)) << "the colours change with brightness";
    EXPECT_EQ(level, 128);
}

TEST_F(Lighting, PressShowsCyanThenWhiteThenFadesBackToTheNoise) {
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    uint32_t  at   = timer_read32();
    tap(g);
    for (unsigned ms : {40u, 300u, 700u, 1000u, 1300u, 1900u, 2100u}) {
        idle_for(ms - (timer_read32() - at));
        SCOPED_TRACE(testing::Message() << ms << " ms after the press");
        EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], ms));
        EXPECT_TRUE(unlit_except(flushed, base, {led(g)}));
    }
    EXPECT_TRUE(unlit_except(after(100), base));
}

TEST_F(Lighting, TrailsHoldTheirColourThenFade) {
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    uint32_t  at   = timer_read32();
    tap(g);
    recording = true;
    idle_for(2200);
    std::vector<rgb_t> seen;
    for (const Frame& frame : recorded) {
        seen.push_back(frame[led(g)]);
    }
    // Cyan for 151 steps of 4 ms, then into white, which holds for 151 steps
    // of 8 ms and fades into the noise.
    auto frames = [&](rgb_t colour) { return std::count(seen.begin(), seen.end(), colour) * (frame_ms + 1); };
    EXPECT_NEAR(frames(cyan), 151 * cyan_speed, 2 * (frame_ms + 1));
    EXPECT_NEAR(frames(white), 1208 - 1000, 3 * (frame_ms + 1));
    EXPECT_TRUE(seen.front() == cyan);
    EXPECT_TRUE(seen.back() == base[led(g)]);
    (void)at;
}

TEST_F(Lighting, CyanFadesIntoWhiteThroughTheFrameBuffersRed) {
    // The frame buffer holds white's red as 232, so cyan fading into it never
    // gets past red 231 before white shows.
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    tap(g);
    recording = true;
    idle_for(1100);
    uint8_t highest = 0;
    for (const Frame& frame : recorded) {
        rgb_t c = frame[led(g)];
        if (c.g == 255 && c.b == 255 && c.r != 255) {
            highest = std::max(highest, c.r);
        }
    }
    EXPECT_GT(highest, 200);
    EXPECT_LE(highest, 231);
    (void)base;
}

TEST_F(Lighting, TrailsOnDifferentKeysOverlap) {
    Frame     base = restart(0);
    KeymapKey f = key(KC_F), j = key(KC_J);
    uint32_t  at = timer_read32();
    tap(f);
    idle_for(600 - (timer_read32() - at));
    tap(j);
    idle_for(900 - (timer_read32() - at));
    EXPECT_TRUE(shows_trail(flushed[led(f)], base[led(f)], 900));
    EXPECT_TRUE(shows_trail(flushed[led(j)], base[led(j)], 300));
    EXPECT_TRUE(unlit_except(flushed, base, {led(f), led(j)}));
    idle_for(2100 - (timer_read32() - at));
    EXPECT_TRUE(unlit_except(flushed, base, {led(j)}));
    idle_for(2700 - (timer_read32() - at));
    EXPECT_TRUE(unlit_except(flushed, base));
}

TEST_F(Lighting, PressingAgainRestartsTheTrail) {
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    uint32_t  at   = timer_read32();
    tap(g);
    idle_for(1500 - (timer_read32() - at));
    at = timer_read32();
    tap(g);
    for (unsigned ms : {100u, 1500u, 1900u}) {
        idle_for(ms - (timer_read32() - at));
        SCOPED_TRACE(testing::Message() << ms << " ms after the second press");
        EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], ms));
    }
    EXPECT_TRUE(unlit_except(after(200), base));
}

TEST_F(Lighting, HoldingAKeyFadesItsTrailOnce) {
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    uint32_t  at   = timer_read32();
    press(g);
    idle_for(1000 - (timer_read32() - at));
    EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], 1000));
    idle_for(2100 - (timer_read32() - at));
    EXPECT_TRUE(unlit_except(flushed, base));
    release(g);
    EXPECT_TRUE(unlit_except(after(100), base));
}

TEST_F(Lighting, DimsAfterFiveIdleMinutesAndTurnsOffAfterTen) {
    Frame base = restart(0);
    idle_until(dim_ms - 1000);
    idle_for(3 * frame_ms);
    EXPECT_EQ(level, 255) << "dimmed early";
    idle_until(dim_ms);
    idle_for(1000);
    EXPECT_GT(level, 127) << "dimmed at once, not over 2 s";
    EXPECT_LT(level, 255);
    idle_for(1100);
    EXPECT_EQ(level, 127);
    idle_until(off_ms - 1000);
    idle_for(3 * frame_ms);
    EXPECT_EQ(level, 127) << "off early";
    idle_until(off_ms);
    idle_for(1500);
    EXPECT_GT(level, 0) << "off at once, not over 3 s";
    EXPECT_LT(level, 127);
    idle_for(1600);
    EXPECT_EQ(level, 0);
    // The driver sends nothing at level 0, so the effect gives it black.
    EXPECT_TRUE(unlit_except(flushed, Frame{}));
}

TEST_F(Lighting, TheDriverDimsTheEffectsColours) {
    Frame base = restart(0);
    idle_until(dim_ms + 3000);
    idle_for(2100);
    ASSERT_EQ(level, 127);
    EXPECT_TRUE(unlit_except(flushed, base));
}

TEST_F(Lighting, InputBringsTheLightsBackOverHalfASecond) {
    KeymapKey g = key(KC_G);
    for (uint32_t idle : {dim_ms + 3000, off_ms + 4000}) {
        SCOPED_TRACE(testing::Message() << "after " << idle / 1000 << " s idle");
        Frame base = restart(0);
        idle_until(idle);
        idle_for(3100);
        uint8_t dimmed = level;
        ASSERT_EQ(dimmed, idle < off_ms ? 127 : 0);
        uint32_t at = timer_read32();
        tap(g);
        idle_for(250 - (timer_read32() - at));
        EXPECT_GT(level, dimmed);
        EXPECT_LT(level, 255);
        EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], timer_read32() - at));
        EXPECT_TRUE(unlit_except(flushed, base, {led(g)}));
        idle_for(600 - (timer_read32() - at));
        EXPECT_EQ(level, 255);
    }
}

TEST_F(Lighting, OffWhileTheHostSleeps) {
    Frame base = restart(0);
    rgb_matrix_set_suspend_state(true);
    Frame off{};
    EXPECT_TRUE(unlit_except(flushed, off)) << "not off at once";
    EXPECT_TRUE(unlit_except(after(10 * frame_ms), off));
    rgb_matrix_set_suspend_state(false);
    EXPECT_TRUE(unlit_except(after(3 * frame_ms), base));
}

TEST_F(Lighting, NoiseIsSmoothAcrossTheTimerWrapping) {
    set_time(UINT32_MAX - 1000);
    last_matrix_activity_trigger();
    idle_for(3 * frame_ms);
    recording = true;
    idle_for(2000);
    ASSERT_LT(timer_read32(), 2000u);
    expect_smooth(1, 16);
}

TEST_F(Lighting, TrailSurvivesTheTimerWrapping) {
    set_time(UINT32_MAX - 700);
    last_matrix_activity_trigger();
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    uint32_t  at   = timer_read32();
    tap(g);
    idle_for(1000 - (timer_read32() - at));
    ASSERT_LT(timer_read32(), at);
    EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], 1000));
    idle_for(2100 - (timer_read32() - at));
    EXPECT_TRUE(unlit_except(flushed, base));
}

TEST_F(Lighting, APressLightsOnce) {
    Frame     base = restart(0);
    KeymapKey g    = key(KC_G);
    tap(g);
    // Past 65.5 s, where QMK's hit tracker would lose count of the press.
    for (int s = 0; s < 70; s++) {
        idle_for(1000);
        if (s >= 2) {
            ASSERT_TRUE(unlit_except(flushed, base)) << s << " s after the press";
        }
    }
}

TEST_F(Lighting, APressAfterAQuietMinuteTrails) {
    // QMK's hit tracker drops its newest presses once one is 65.5 s old.
    Frame     base = restart(0);
    KeymapKey g = key(KC_G), j = key(KC_J);
    tap(g);
    idle_for(UINT16_MAX - 20);
    for (int ms = 0; ms < 40; ms += 2) {
        uint32_t at = timer_read32();
        tap(j);
        idle_for(3 * frame_ms);
        ASSERT_TRUE(shows_trail(flushed[led(j)], base[led(j)], timer_read32() - at)) << "a press " << ms << " ms in";
        idle_for(2100);
    }
}

TEST_F(Lighting, AKeyRappySnappyHoldsBackStillTrails) {
    // Stock starts trails from the switches, so A and D at the same depth,
    // which it reports as neither, both light.
    Frame     base = restart(0);
    KeymapKey a = key(KC_A), d = key(KC_D);
    uint32_t  at = timer_read32();
    hold_back(a, true);
    hold_back(d, true);
    idle_for(30);
    hold_back(a, false);
    hold_back(d, false);
    idle_for(300 - (timer_read32() - at));
    EXPECT_TRUE(shows_trail(flushed[led(a)], base[led(a)], 300));
    EXPECT_TRUE(shows_trail(flushed[led(d)], base[led(d)], 300));
    EXPECT_TRUE(unlit_except(flushed, base, {led(a), led(d)}));
}

TEST_F(Lighting, RappySnappyHandingOverStartsNoTrail) {
    // A goes down and is reported, D goes deeper and takes over, then A
    // again: neither switch is let go, so no trail starts after the first.
    Frame     base = restart(0);
    KeymapKey a = key(KC_A), d = key(KC_D);
    press(a);
    idle_for(20);
    hold_back(d, true);
    idle_for(2500);
    ASSERT_TRUE(unlit_except(flushed, base));
    // QMK's press and release each run a scan, so the switch held back first never reads as let go.
    hold_back(a, true);
    release(a);
    press(d);
    hold_back(d, false);
    EXPECT_TRUE(unlit_except(after(300), base));
    hold_back(d, true);
    release(d);
    press(a);
    hold_back(a, false);
    EXPECT_TRUE(unlit_except(after(300), base));
    release(a);
    hold_back(d, false);
    EXPECT_TRUE(unlit_except(after(300), base));
}

TEST_F(Lighting, AHeldBackKeyKeepsTheLightsOn) {
    KeymapKey a = key(KC_A);
    hold_back(a, true);
    idle_until(off_ms + 4000);
    idle_for(3100);
    EXPECT_EQ(level, 255);
    hold_back(a, false);
}

TEST_F(Lighting, AHeldBackPressWakesTheLightsForGood) {
    restart(0);
    idle_until(dim_ms + 3000);
    idle_for(3100);
    ASSERT_EQ(level, 127);
    KeymapKey a = key(KC_A);
    hold_back(a, true);
    idle_for(5);
    hold_back(a, false);
    idle_for(600);
    EXPECT_EQ(level, 255);
    idle_for(3000);
    EXPECT_EQ(level, 255) << "dimmed again with the press not counted as input";
}

TEST_F(Lighting, PressesWhileTheHostSleepsLeaveNoTrail) {
    Frame base = restart(0);
    rgb_matrix_set_suspend_state(true);
    idle_for(3 * frame_ms);
    KeymapKey a = key(KC_A);
    hold_back(a, true);
    idle_for(20);
    hold_back(a, false);
    idle_for(100);
    rgb_matrix_set_suspend_state(false);
    EXPECT_TRUE(unlit_except(after(3 * frame_ms), base));
}

TEST_F(Lighting, AHeldKeyKeepsTheLightsOn) {
    KeymapKey g = key(KC_G);
    press(g);
    idle_until(off_ms + 4000);
    idle_for(3100);
    EXPECT_EQ(level, 255);
    release(g);
}

TEST_F(Lighting, TheEffectsStopOnceTheLightsAreOff) {
    // Input brings the noise back from where it stopped, so waking after
    // another 2 s off shows what waking at once does.
    KeymapKey          g = key(KC_G);
    std::vector<Frame> back;
    for (unsigned off : {0u, 2000u}) {
        restart(255);
        idle_until(off_ms);
        idle_for(3100);
        ASSERT_EQ(level, 0);
        EXPECT_TRUE(unlit_except(after(off), Frame{})) << "the lights show while off";
        tap(g);
        // The fade back starts at level 0, which shows nothing, so this waits for a frame it shows.
        back.push_back(after(4 * frame_ms));
        ASSERT_GT(stock_rgb_gamma[level], 0);
    }
    int moved = 0;
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        if (i == led(g)) {
            continue;
        }
        moved = std::max({moved, abs(back[1][i].r - back[0][i].r), abs(back[1][i].g - back[0][i].g), abs(back[1][i].b - back[0][i].b)});
    }
    EXPECT_LT(moved, 64);
}

// Profile 0's Fn RGB layer as the board returned it to GetRgbLayer, RGB565 by
// matrix row and column. The protocol's rows are 21 wide.

// Long enough for any trail to fade out.
static constexpr unsigned trails_fade_ms = 10000;

static const uint16_t stock_fn_layer[6][21] = {
    {},
    {0xF815, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0x781F, 0xF815},
    {},
    {0, 0, 0, 0, 0, 0, 0x001F, 0x001F, 0x001F, 0x001F},
    {0x4A69, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x52AA},
    {0x52AA, 0x4A69, 0x4A69, 0x52AA, 0x4A69, 0x52AA, 0x52AA, 0x52AA, 0x52AA, 0x52AA, 0x52AA, 0x52AA, 0x52AA, 0x4A69},
};

// Stock widens RGB565 by setting the low bits of each channel that is not 0.
static rgb_t stock_rgb565(uint16_t c) {
    uint8_t r = (c >> 11) << 3, g = ((c >> 5) & 0x3F) << 2, b = (c & 0x1F) << 3;
    return {(uint8_t)(r ? r + 7 : 0), (uint8_t)(g ? g + 3 : 0), (uint8_t)(b ? b + 7 : 0)};
}

TEST_F(Wooting, FnLightingIsTheStockLayerAtEveryMatrixPosition) {
    for (uint8_t row = 0; row < 6; row++) {
        for (uint8_t col = 0; col < 21; col++) {
            SCOPED_TRACE(testing::Message() << "row " << +row << " col " << +col);
            if (col < MATRIX_COLS) {
                EXPECT_EQ(fn_lighting[row][col], stock_rgb565(stock_fn_layer[row][col]));
            } else {
                EXPECT_EQ(stock_fn_layer[row][col], 0) << "a colour past the matrix";
            }
        }
    }
}

TEST_F(Wooting, FnLightingIsOnWhileEitherFnKeyIsHeld) {
    std::vector<KeymapKey> fn = fns();
    EXPECT_FALSE(fn_lighting_shown());
    for (const KeymapKey& one : fn) {
        press(one);
        EXPECT_TRUE(fn_lighting_shown());
        release(one);
        EXPECT_FALSE(fn_lighting_shown());
    }
    for (bool first_released_first : {true, false}) {
        SCOPED_TRACE(first_released_first ? "release in press order" : "release in reverse order");
        press(fn[0]);
        press(fn[1]);
        EXPECT_TRUE(fn_lighting_shown());
        release(first_released_first ? fn[0] : fn[1]);
        EXPECT_TRUE(fn_lighting_shown());
        release(first_released_first ? fn[1] : fn[0]);
        EXPECT_FALSE(fn_lighting_shown());
    }
}

class FnLighting : public Lighting {
   protected:
    // Every LED as stock shows it with Fn held, found through keyboard.json's LED layout.
    Frame stock() {
        Frame frame{};
        int   leds = 0;
        for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
            for (uint8_t col = 0; col < MATRIX_COLS; col++) {
                uint8_t i = g_led_config.matrix_co[row][col];
                if (i != NO_LED) {
                    frame[i] = stock_rgb565(stock_fn_layer[row][col]);
                    leds++;
                }
            }
        }
        EXPECT_EQ(leds, RGB_MATRIX_LED_COUNT);
        return frame;
    }

    testing::AssertionResult shows(const Frame& actual, const Frame& expected) {
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            if (!(actual[i] == expected[i])) {
                return testing::AssertionFailure() << "LED " << +i << " is " << actual[i] << ", not " << expected[i];
            }
        }
        return testing::AssertionSuccess();
    }
};

TEST_F(FnLighting, HoldingFnShowsTheStockLayerAndNothingElse) {
    ASSERT_EQ(RGB_MATRIX_LED_COUNT, 63);
    for (const KeymapKey& fn : fns()) {
        SCOPED_TRACE(testing::Message() << "Fn at row " << +fn.position.row << " col " << +fn.position.col);
        restart(255);
        press(fn);
        idle_for(3 * frame_ms);
        recording = true;
        idle_for(2000);
        recording = false;
        ASSERT_GT(recorded.size(), 100u);
        for (const Frame& frame : recorded) {
            ASSERT_TRUE(shows(frame, stock()));
        }
        recorded.clear();
        release(fn);
    }
}

TEST_F(FnLighting, TheLayerLandsOnTheKeysAsOnTheBoard) {
    rgb_t pink = stock_rgb565(0xF815), violet = stock_rgb565(0x781F), blue = stock_rgb565(0x001F);
    rgb_t dark = stock_rgb565(0x4A69), grey = stock_rgb565(0x52AA), off{0, 0, 0};
    press(fns()[0]);
    idle_for(3 * frame_ms);
    auto is = [&](KeymapKey k, rgb_t colour) {
        SCOPED_TRACE(testing::Message() << "row " << +k.position.row << " col " << +k.position.col);
        EXPECT_EQ(flushed[led(k)], colour);
    };
    is(key(KC_ESC), pink);
    is(at(1, 13), pink);
    for (uint16_t code : {KC_1, KC_2, KC_3, KC_4, KC_5, KC_6, KC_7, KC_8, KC_9, KC_0, KC_MINS, KC_EQL}) {
        is(key(code), violet);
    }
    for (uint16_t code : {KC_H, KC_J, KC_K, KC_L}) {
        is(key(code), blue);
    }
    for (uint16_t code : {KC_A, KC_S, KC_D, KC_F, KC_G, KC_Q, KC_P, KC_ENT, KC_Z, KC_SLSH, KC_TAB, KC_BSLS}) {
        is(key(code), off);
    }
    is(caps(), off);
    is(key(KC_LSFT), dark);
    is(key(KC_RSFT), grey);
    is(key(KC_LCTL), grey);
    is(key(KC_LALT), dark);
    is(key(KC_LGUI), dark);
    is(key(KC_RGUI), grey);
    is(key(KC_RALT), grey);
    is(key(KC_RCTL), grey);
    // The split space bar: Space, Fn and Backspace, then the Fn right of Right Ctrl.
    is(key(KC_SPC), dark);
    is(at(5, 6), grey);
    is(at(5, 8), grey);
    is(at(5, 13), dark);
}

TEST_F(FnLighting, TheLayerStaysUntilTheLastFnKeyIsReleased) {
    std::vector<KeymapKey> fn = fns();
    for (bool first_released_first : {true, false}) {
        SCOPED_TRACE(first_released_first ? "release in press order" : "release in reverse order");
        Frame base = restart(0);
        press(fn[0]);
        press(fn[1]);
        EXPECT_TRUE(shows(after(3 * frame_ms), stock()));
        release(first_released_first ? fn[0] : fn[1]);
        EXPECT_TRUE(shows(after(3 * frame_ms), stock()));
        release(first_released_first ? fn[1] : fn[0]);
        EXPECT_TRUE(unlit_except(after(3 * frame_ms), base, {led(fn[0]), led(fn[1])}));
        idle_for(trails_fade_ms);
    }
}

TEST_F(FnLighting, TheNoiseMovesOnByTheTimeFnWasHeld) {
    // Stock does not draw the effects under the Fn layer, and the first frame
    // after it passes them the whole time it was up.
    KeymapKey fn = fns()[0];
    restart(255);
    idle_for(500);
    press(fn);
    idle_for(3000);
    release(fn);
    Frame held = after(500);
    restart(255);
    Frame early = after(1000), unheld = after(3000);
    ASSERT_FALSE(unlit_except(unheld, early)) << "the noise does not move in 3 s";
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        if (i != led(fn)) {
            ASSERT_PRED3(near, held[i], unheld[i], 32) << "LED " << +i;
        }
    }
}

TEST_F(FnLighting, APressWhileFnIsHeldTrailsFromTheRelease) {
    Frame     base = restart(0);
    KeymapKey fn = fns()[0], g = key(KC_G);
    press(fn);
    idle_for(500);
    tap(g);
    idle_for(1000);
    uint32_t at = timer_read32();
    release(fn);
    for (unsigned ms : {100u, 700u, 1500u}) {
        idle_for(ms - (timer_read32() - at));
        SCOPED_TRACE(testing::Message() << ms << " ms after Fn is released");
        EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], ms));
        EXPECT_TRUE(shows_trail(flushed[led(fn)], base[led(fn)], ms));
        EXPECT_TRUE(unlit_except(flushed, base, {led(g), led(fn)}));
    }
}

TEST_F(FnLighting, ATrailFadingWhenFnIsPressedMovesOnByTheTimeFnWasHeld) {
    Frame     base = restart(0);
    KeymapKey fn = fns()[0], g = key(KC_G);
    tap(g);
    idle_for(500);
    press(fn);
    idle_for(1000);
    uint32_t at = timer_read32();
    release(fn);
    idle_for(300 - (timer_read32() - at));
    EXPECT_TRUE(shows_trail(flushed[led(g)], base[led(g)], 1800));
    // Fn's own press is still at 251 when the layer goes, and the first
    // frame's 1 s is 254 of cyan's steps, which stock counts in 8 bits and
    // which put it out. White's 127 steps do not, so it shows from the release.
    EXPECT_EQ(flushed[led(fn)], white);
}

TEST_F(FnLighting, FollowsTheBrightnessLikeTheEffects) {
    hsv_t hsv = rgb_matrix_get_hsv();
    rgb_matrix_sethsv_noeeprom(hsv.h, hsv.s, hsv.v / 2);
    press(fns()[0]);
    // Stock scales both at the flush, which here is the driver's level.
    EXPECT_TRUE(shows(after(3 * frame_ms), stock()));
    EXPECT_EQ(level, hsv.v / 2);
}

// Stock's Caps Lock indicator: the profile binds Caps Lock to the key at row
// 3 col 0 and colours it 0xFFFF, which it shows over everything else.
class CapsIndicator : public FnLighting {
   protected:
    rgb_t white = stock_rgb565(0xFFFF);

    void host_leds(bool num, bool caps, bool scroll) {
        led_t leds{};
        leds.num_lock    = num;
        leds.caps_lock   = caps;
        leds.scroll_lock = scroll;
        driver.set_leds(leds.raw);
    }
};

TEST_F(CapsIndicator, LightsItsKeyWhiteOverTheNoise) {
    Frame base = restart(0);
    host_leds(false, true, false);
    Frame lit = after(3 * frame_ms);
    EXPECT_EQ(lit[led(caps())], white);
    EXPECT_TRUE(unlit_except(lit, base, {led(caps())}));
    host_leds(false, false, false);
    EXPECT_TRUE(unlit_except(after(3 * frame_ms), base));
}

TEST_F(CapsIndicator, TheFnLayerCoversItUntilCapsLockChanges) {
    // Stock draws the Fn layer over the indicator, and draws the indicator
    // again under the layer only when Caps Lock changes.
    for (const KeymapKey& fn : fns()) {
        SCOPED_TRACE(testing::Message() << "Fn at row " << +fn.position.row << " col " << +fn.position.col);
        Frame base = restart(0);
        host_leds(false, true, false);
        idle_for(3 * frame_ms);
        press(fn);
        EXPECT_TRUE(shows(after(3 * frame_ms), stock()));
        EXPECT_TRUE(shows(after(2000), stock()));
        host_leds(false, false, false);
        EXPECT_TRUE(shows(after(3 * frame_ms), stock()));
        host_leds(false, true, false);
        Frame held = after(3 * frame_ms), expected = stock();
        expected[led(caps())] = white;
        EXPECT_TRUE(shows(held, expected));
        release(fn);
        Frame released = after(3 * frame_ms);
        EXPECT_EQ(released[led(caps())], white);
        EXPECT_TRUE(unlit_except(released, base, {led(caps()), led(fn)}));
        host_leds(false, false, false);
        idle_for(trails_fade_ms);
    }
}

TEST_F(CapsIndicator, ShowsOverTheFnLayerWhenFnWakesTheLights) {
    // Pressing Fn while dimmed starts the fade back, and stock draws the
    // indicator under the layer while it fades.
    restart(0);
    host_leds(false, true, false);
    idle_until(dim_ms + 3000);
    idle_for(3100);
    ASSERT_EQ(level, 127);
    press(fns()[0]);
    Frame held = after(3 * frame_ms), expected = stock();
    expected[led(caps())] = white;
    EXPECT_TRUE(shows(held, expected));
    EXPECT_TRUE(shows(after(1000), expected)) << "it stays after the fade";
    release(fns()[0]);
    host_leds(false, false, false);
}

TEST_F(CapsIndicator, CoversTheTrailOfItsKey) {
    Frame base = restart(0);
    host_leds(false, true, false);
    tap(caps());
    for (unsigned ms : {50u, 500u, 1500u}) {
        idle_for(ms);
        EXPECT_EQ(flushed[led(caps())], white) << ms << " ms after the press";
    }
    host_leds(false, false, false);
    EXPECT_TRUE(unlit_except(after(trails_fade_ms), base));
}

TEST_F(CapsIndicator, NumAndScrollLockShowNothing) {
    Frame base = restart(0);
    host_leds(true, false, true);
    EXPECT_TRUE(unlit_except(after(3 * frame_ms), base));
}
