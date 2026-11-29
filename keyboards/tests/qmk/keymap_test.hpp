#pragma once

#include <initializer_list>
#include <vector>

#include "test_common.hpp"

extern "C" {
#include "keymap_introspection.h"
}

using testing::InSequence;

// Runs the board's real keymap.c, which test.mk puts ahead of QMK's empty
// test keymap, so layers, transparency and process_record_user all apply.
class KeymapTest : public TestFixture {
   protected:
    TestDriver driver;

    void SetUp() override {
        ASSERT_GE(keymap_layer_count(), 2) << "test.mk did not find the board's keymap.c";
        for (uint8_t layer = 0; layer < keymap_layer_count(); layer++) {
            for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
                for (uint8_t col = 0; col < MATRIX_COLS; col++) {
                    add_key(KeymapKey(layer, col, row, keycode_at_keymap_location(layer, row, col)));
                }
            }
        }
    }

    // Every key whose base layer keycode is `code`; fails unless there is one.
    std::vector<KeymapKey> keys(uint16_t code) {
        std::vector<KeymapKey> found;
        for (const KeymapKey& key : keymap) {
            if (key.layer == 0 && key.code == code) {
                found.push_back(key);
            }
        }
        EXPECT_FALSE(found.empty()) << "no key sends " << get_keycode_string(code) << " on the base layer";
        return found;
    }

    KeymapKey key(uint16_t code) {
        std::vector<KeymapKey> found = keys(code);
        EXPECT_EQ(found.size(), 1u) << get_keycode_string(code) << " is not on exactly one key";
        return found.empty() ? KeymapKey(0, 0, 0, KC_NO) : found.front();
    }

    uint16_t base(uint8_t row, uint8_t col) {
        return keycode_at_keymap_location(0, row, col);
    }

    KeymapKey at(uint8_t row, uint8_t col) {
        return KeymapKey(0, col, row, base(row, col));
    }

    void tap(KeymapKey key) {
        press(key);
        release(key);
    }

    void expect_reports(std::initializer_list<std::vector<uint8_t>> reports) {
        InSequence seq;
        for (const std::vector<uint8_t>& report : reports) {
            EXPECT_CALL(driver, send_keyboard_mock(KeyboardReport(report)));
        }
    }

    void press(KeymapKey key) {
        key.press();
        run_one_scan_loop();
    }

    void release(KeymapKey key) {
        key.release();
        run_one_scan_loop();
    }

    // Presses `chord` in order and releases it in reverse, expecting exactly
    // `reports`, in order.
    void expect_chord(std::initializer_list<KeymapKey> chord, std::initializer_list<std::vector<uint8_t>> reports) {
        expect_reports(reports);
        for (const KeymapKey& key : chord) {
            press(key);
        }
        for (auto key = std::rbegin(chord); key != std::rend(chord); ++key) {
            release(*key);
        }
        VERIFY_AND_CLEAR(driver);
    }

    // Fn plus every base layer key that sends `from` taps `to`.
    void expect_fn(KeymapKey fn, uint16_t from, uint8_t to) {
        for (const KeymapKey& key : keys(from)) {
            SCOPED_TRACE(testing::Message() << "Fn + " << get_keycode_string(from) << " at row " << +key.position.row << " col " << +key.position.col);
            expect_chord({fn, key}, {{to}, {}});
        }
    }

    // Each base layer modifier still applies while Fn is held, pressed
    // after Fn so it resolves through the Fn layer.
    void expect_mods_pass_through_fn(KeymapKey fn, uint16_t layer_key, uint8_t layer_code) {
        KeymapKey target = key(layer_key);
        int       mods   = 0;
        for (const KeymapKey& mod : keymap) {
            if (mod.layer != 0 || !IS_MODIFIER_KEYCODE(mod.code)) {
                continue;
            }
            mods++;
            uint8_t code = (uint8_t)mod.code;
            SCOPED_TRACE(testing::Message() << "Fn + " << get_keycode_string(code));
            expect_chord({fn, mod, target}, {{code}, {code, layer_code}, {code}, {}});
        }
        EXPECT_GT(mods, 0) << "no modifiers on the base layer";
    }
};
