#include "../split_test.hpp"

extern "C" {
#include "../../../quantum/bootmagic/bootmagic.h"
}

class Corne : public SplitTest {
   protected:
    KeymapKey fn() {
        return at(7, 3);
    }

    // Only the bootloader key lights, blue: Q on the left half and P on the right.
    Frame bootmagic_frame(bool left) {
        return palette({}, {}, {(uint16_t)(left ? KC_Q : KC_P)}, {}, {});
    }
};

using SplitLighting = Corne;

// gtest runs this first, so its frames are the first since the board powered on.
TEST_F(Corne, AColdStartRevealsBothHalvesOnceTheyAreLinked) {
    if (!cold()) {
        GTEST_SKIP() << "the effect already ran in this test binary, so this is not a cold start";
    }
    // The other half has not registered its callback yet, so it does not answer.
    answers       = false;
    Frame waiting = after(1000);
    EXPECT_TRUE(waiting == Frame{}) << "the half with USB revealed before the other half answered";
    EXPECT_GE(syncs.size(), 9u);
    for (const Sync& sync : syncs) {
        EXPECT_EQ(sync.elapsed, 0) << "the reveal had not started";
    }
    answers = true;
    syncs.clear();
    for (int ms = 0; ms < 200 && syncs.empty(); ms++) {
        run_one_scan_loop();
    }
    ASSERT_EQ(syncs.size(), 1u);
    EXPECT_TRUE(syncs[0].delivered);
    expect_reveal(half_leds(true));
}

#include "../split_lighting_tests.inc"
#include "../split_music_tests.inc"

TEST_F(Corne, Base) {
    EXPECT_EQ(keymap_layer_count(), 2);
    EXPECT_KEYCODE_EQ(base(3, 3), KC_LALT);
    EXPECT_KEYCODE_EQ(base(3, 4), KC_LGUI);
    EXPECT_KEYCODE_EQ(base(3, 5), KC_SPC);
    EXPECT_KEYCODE_EQ(base(7, 5), KC_BSPC);
    EXPECT_KEYCODE_EQ(base(7, 4), KC_RGUI);
    EXPECT_KEYCODE_EQ(base(2, 0), KC_LSFT);
    EXPECT_KEYCODE_EQ(base(2, 1), KC_Z);
    EXPECT_KEYCODE_EQ(base(0, 6), KC_EQL);
    EXPECT_KEYCODE_EQ(base(4, 6), KC_MINS);
    EXPECT_KEYCODE_EQ(base(1, 6), KC_LBRC);
    EXPECT_KEYCODE_EQ(base(5, 6), KC_RBRC);
}

TEST_F(Corne, BootmagicIsQOnTheLeftAndPOnTheRight) {
    EXPECT_KEYCODE_EQ(base(BOOTMAGIC_ROW, BOOTMAGIC_COLUMN), KC_Q);
    EXPECT_KEYCODE_EQ(base(BOOTMAGIC_ROW_RIGHT, BOOTMAGIC_COLUMN_RIGHT), KC_P);
}

TEST_F(Corne, FnLayer) {
    const uint8_t top[]    = {KC_Q, KC_W, KC_E, KC_R, KC_T, KC_Y, KC_U, KC_I, KC_O, KC_P};
    const uint8_t digits[] = {KC_1, KC_2, KC_3, KC_4, KC_5, KC_6, KC_7, KC_8, KC_9, KC_0};
    const uint8_t bottom[] = {KC_Z, KC_X, KC_C, KC_V, KC_B, KC_N, KC_M, KC_COMM, KC_DOT, KC_SLSH};
    for (int i = 0; i < 10; i++) {
        expect_fn(fn(), top[i], digits[i]);
        expect_fn(fn(), bottom[i], (uint8_t)(KC_F1 + i));
    }
    expect_fn(fn(), KC_EQL, KC_F12);
    expect_fn(fn(), KC_MINS, KC_F11);
    expect_fn(fn(), KC_ESC, KC_GRV);
    expect_fn(fn(), KC_TAB, KC_LCTL);
    expect_fn(fn(), KC_BSPC, KC_DEL);
    expect_fn(fn(), KC_H, KC_LEFT);
    expect_fn(fn(), KC_J, KC_DOWN);
    expect_fn(fn(), KC_K, KC_UP);
    expect_fn(fn(), KC_L, KC_RIGHT);
}

TEST_F(Corne, FnPassesHomeRowAndModifiersThrough) {
    for (uint8_t code : {KC_A, KC_S, KC_D, KC_F, KC_G, KC_LSFT}) {
        expect_fn(fn(), code, code);
    }
    expect_mods_pass_through_fn(fn(), KC_H, KC_LEFT);
}

// No base key sends Control, which Kanata's gaming layer needs for Ctrl+Super+G.
TEST_F(Corne, FnTabIsControlForCtrlSuperG) {
    expect_chord({fn(), key(KC_TAB), key(KC_LALT), key(KC_G)},
                 {{KC_LCTL}, {KC_LCTL, KC_LALT}, {KC_LCTL, KC_LALT, KC_G}, {KC_LCTL, KC_LALT}, {KC_LCTL}, {}});
}

TEST_F(Corne, FnLightsTheKeysByWhatTheyDoOnBothHalves) {
    settle();
    Frame expected = palette({KC_ESC, KC_BSPC},
                             {KC_Q, KC_W, KC_E, KC_R, KC_T, KC_Y, KC_U, KC_I, KC_O, KC_P, KC_Z, KC_X, KC_C, KC_V, KC_B, KC_N, KC_M, KC_COMM, KC_DOT, KC_SLSH, KC_EQL, KC_MINS},
                             {KC_H, KC_J, KC_K, KC_L}, {KC_LSFT, KC_LALT, KC_LGUI, KC_SPC}, {KC_TAB, KC_RGUI, MO(1)});
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        press(fn());
        EXPECT_TRUE(half_shows(left, after(3 * frame_ms), expected));
        release(fn());
        idle_for(3 * frame_ms);
    }
}
