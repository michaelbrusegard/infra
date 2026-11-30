#include "../split_test.hpp"

extern "C" {
#include "../../../quantum/bootmagic/bootmagic.h"
}

class Lulu : public SplitTest {
   protected:
    KeymapKey fn() {
        return key(MO(1));
    }

    // The whole half lights red.
    Frame bootmagic_frame(bool left) {
        Frame frame{};
        for (uint8_t i : half_leds(left)) {
            frame[i] = split_pwm({255, 0, 0});
        }
        EXPECT_EQ(split_pwm({255, 0, 0}), (rgb_t{84, 0, 0}));
        return frame;
    }
};

using SplitLighting = Lulu;

// gtest runs this first, so its frames are the first since the board powered on.
TEST_F(Lulu, AColdStartRevealsAloneWhenTheOtherHalfNeverAnswers) {
    if (!cold()) {
        GTEST_SKIP() << "the effect already ran in this test binary, so this is not a cold start";
    }
    connected = false;
    idle_for(2999 - timer_read32());
    EXPECT_TRUE(flushed == Frame{}) << "revealed before the wait for the other half was over";
    EXPECT_TRUE(syncs.empty()) << "LIGHTING_SYNC was sent with the halves apart";
    expect_reveal(half_leds(true));
}

#include "../split_lighting_tests.inc"
#include "../split_music_tests.inc"

TEST_F(Lulu, BootmagicIsTheTopOuterKeyOfEachHalf) {
    EXPECT_KEYCODE_EQ(base(BOOTMAGIC_ROW, BOOTMAGIC_COLUMN), KC_EQL);
    EXPECT_KEYCODE_EQ(base(BOOTMAGIC_ROW_RIGHT, BOOTMAGIC_COLUMN_RIGHT), KC_MINS);
    EXPECT_GE(BOOTMAGIC_ROW_RIGHT, MATRIX_ROWS / 2) << "the right half only scans its own rows at power-on";
}

TEST_F(Lulu, FnLayer) {
    expect_fn(fn(), KC_ESC, KC_GRV);
    expect_fn(fn(), KC_BSPC, KC_DEL);
    expect_fn(fn(), KC_MINS, KC_F11);
    expect_fn(fn(), KC_EQL, KC_F12);
    expect_fn(fn(), KC_H, KC_LEFT);
    expect_fn(fn(), KC_J, KC_DOWN);
    expect_fn(fn(), KC_K, KC_UP);
    expect_fn(fn(), KC_L, KC_RIGHT);
}

TEST_F(Lulu, FnPassesHomeRowAndModifiersThrough) {
    for (uint8_t code : {KC_A, KC_S, KC_D, KC_F}) {
        expect_fn(fn(), code, code);
    }
    expect_mods_pass_through_fn(fn(), KC_H, KC_LEFT);
}

TEST_F(Lulu, FnLightsTheKeysByWhatTheyDoOnBothHalvesAndNotTheUnderglow) {
    settle();
    Frame expected = palette({KC_ESC, KC_BSPC}, {KC_EQL, KC_1, KC_2, KC_3, KC_4, KC_5, KC_6, KC_7, KC_8, KC_9, KC_0, KC_MINS}, {KC_H, KC_J, KC_K, KC_L},
                             {KC_LSFT, KC_LALT, KC_LGUI, KC_SPC}, {KC_LCTL, KC_RGUI, KC_RALT, MO(1)});
    int underglow = 0;
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        underglow += HAS_FLAGS(g_led_config.flags[i], LED_FLAG_UNDERGLOW);
    }
    EXPECT_EQ(underglow, 12);
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        press(fn());
        EXPECT_TRUE(half_shows(left, after(3 * frame_ms), expected));
        release(fn());
        idle_for(3 * frame_ms);
    }
}

TEST_F(Lulu, TheUnderglowShowsTheNoiseAndTheReveal) {
    settle();
    Frame lit = after(3 * frame_ms);
    for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        if (HAS_FLAGS(g_led_config.flags[i], LED_FLAG_UNDERGLOW) && i < split_at[0]) {
            EXPECT_FALSE(lit[i] == black) << "underglow LED " << +i;
        }
    }
}
