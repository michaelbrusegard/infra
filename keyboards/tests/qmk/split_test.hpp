#pragma once

#include <cstring>
#include <initializer_list>

#include "lighting_test.hpp"

extern "C" {
#include "eeconfig.h"
#include "fn_palette.h"
#include "noise.h"
#include "split_lighting.h"
#include "split_util.h"
#include "stock_rgb.h"
#include "transactions.h"
#include "trails.h"

void bootmagic_reset_eeprom(void);
}

// Stands in for QMK's split transport: which half this is, whether it has
// USB, whether the halves are linked, whether LIGHTING_SYNC gets through, and
// whether the other half has its callback yet to answer it. Every attempt to
// send it is kept, with what it carried.
static bool left_half, master, connected, delivers, answers;

struct Sync {
    uint16_t elapsed;
    bool     delivered;
};
static std::vector<Sync> syncs;
static slave_callback_t  sync_callback;

extern "C" bool is_keyboard_left(void) {
    return left_half;
}

extern "C" bool is_keyboard_master(void) {
    return master;
}

extern "C" bool is_transport_connected(void) {
    return connected;
}

extern "C" void transaction_register_rpc(int8_t transaction_id, slave_callback_t callback) {
    EXPECT_EQ(transaction_id, LIGHTING_SYNC);
    sync_callback = callback;
}

extern "C" bool transaction_rpc_exec(int8_t transaction_id, uint8_t size, const void* data, uint8_t reply_size, void* reply) {
    EXPECT_EQ(transaction_id, LIGHTING_SYNC);
    EXPECT_EQ(size, sizeof(uint16_t));
    EXPECT_EQ(reply_size, 1);
    uint16_t elapsed;
    memcpy(&elapsed, data, sizeof(elapsed));
    syncs.push_back({elapsed, delivers && answers});
    if (delivers && answers) {
        *(uint8_t*)reply = 1;
    }
    return delivers;
}

static const uint8_t split_at[2] = RGB_MATRIX_SPLIT;

// Profile 0's colours from the stock 2.13.1 firmware, widened from RGB565.
static constexpr rgb_t gold{0xFF, 0xE3, 0x00}, violet{0x7F, 0x00, 0xFF};
static constexpr rgb_t white{0xFF, 0xFF, 0xFF}, cyan{0x00, 0xFF, 0xFF};

// Stock's idle minutes are 61 s.
static constexpr uint32_t dim_ms = 5 * 61000;

// What the LEDs get for a colour the effect drew: the Wooting's PWM at
// `level`, full brightness unless given, capped at LIGHTING_POWER_LIMIT.
static rgb_t split_pwm(rgb_t c, uint8_t level = 255) {
    auto pwm = [level](uint8_t v) { return (uint8_t)(stock_rgb_pwm(v, level) * LIGHTING_POWER_LIMIT / 255); };
    return {pwm(stock_rgb_red(c.r)), pwm(c.g), pwm(c.b)};
}

// A board half's fixture; the board's test adds fn().
class SplitTest : public LightingTest {
   protected:
    void SetUp() override {
        half(true);
        master    = true;
        connected = true;
        delivers  = true;
        answers   = true;
        syncs.clear();
        LightingTest::SetUp();
    }

    // Makes this the left or right half, which draws only its own LEDs.
    void half(bool left) {
        left_half     = left;
        driver_offset = left ? 0 : split_at[0];
        shadow.fill(black);
        flushed.fill(black);
    }

    std::vector<uint8_t> half_leds(bool left) {
        std::vector<uint8_t> leds;
        for (uint8_t i = left ? 0 : split_at[0]; i < (left ? split_at[0] : RGB_MATRIX_LED_COUNT); i++) {
            leds.push_back(i);
        }
        return leds;
    }

    // LIGHTING_SYNC arriving from the half with USB.
    void hear(uint16_t elapsed) {
        ASSERT_NE(sync_callback, nullptr) << "keyboard_post_init_user did not register LIGHTING_SYNC";
        uint8_t answer = 0;
        sync_callback(sizeof(elapsed), &elapsed, sizeof(answer), &answer);
        EXPECT_EQ(answer, 1) << "the other half did not answer";
    }

    // Ends any reveal and lets the half with USB tell the other half.
    void settle() {
        lighting_reveal_from(UINT16_MAX);
        idle_for(3 * frame_ms);
        syncs.clear();
    }

    // The LED of each key, coloured by which list its base layer keycode is in, and black otherwise.
    Frame palette(std::initializer_list<uint16_t> pink, std::initializer_list<uint16_t> violet_keys, std::initializer_list<uint16_t> blue,
                  std::initializer_list<uint16_t> dark, std::initializer_list<uint16_t> grey) {
        Frame frame{};
        auto  in = [](std::initializer_list<uint16_t> codes, uint16_t code) { return std::find(codes.begin(), codes.end(), code) != codes.end(); };
        for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
            for (uint8_t col = 0; col < MATRIX_COLS; col++) {
                uint8_t  i    = g_led_config.matrix_co[row][col];
                uint16_t code = base(row, col);
                if (i == NO_LED) {
                    continue;
                }
                rgb_t colour = black;
                if (in(pink, code)) {
                    colour = FN_PINK;
                } else if (in(violet_keys, code)) {
                    colour = FN_VIOLET;
                } else if (in(blue, code)) {
                    colour = FN_BLUE;
                } else if (in(dark, code)) {
                    colour = FN_DARK_GREY;
                } else if (in(grey, code)) {
                    colour = FN_GREY;
                }
                frame[i] = split_pwm(colour);
            }
        }
        return frame;
    }

    // Every LED of the half shows `expected`.
    testing::AssertionResult half_shows(bool left, const Frame& actual, const Frame& expected) {
        for (uint8_t i : half_leds(left)) {
            if (!(actual[i] == expected[i])) {
                return testing::AssertionFailure() << "LED " << +i << " is " << actual[i] << ", not " << expected[i];
            }
        }
        return testing::AssertionSuccess();
    }
};
