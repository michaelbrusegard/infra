#pragma once

#include <algorithm>
#include <array>
#include <cstring>
#include <initializer_list>

#include "lighting_test.hpp"

extern "C" {
#include "eeconfig.h"
#include "fn_palette.h"
#include "noise.h"
#include "raw_hid.h"
#include "split_lighting.h"
#include "split_util.h"
#include "stock_rgb.h"
#include "transactions.h"
#include "trails.h"

void bootmagic_reset_eeprom(void);
}

// Stands in for QMK's split transport: which half this is, whether it has
// USB, whether the halves are linked, whether a message gets through, and
// whether the other half has its callback yet to answer it. Every attempt to
// send LIGHTING_SYNC or LIGHTING_MUSIC_SYNC is kept, with what it carried.
static bool left_half, master, connected, delivers, answers;

struct Sync {
    uint16_t elapsed;
    bool     delivered;
};
static std::vector<Sync> syncs;
static slave_callback_t  sync_callback;

// LIGHTING_MUSIC_SYNC as it goes over the wire: the report's id and age,
// little-endian, then bytes 4 to 27 of the host's report.
typedef std::array<uint8_t, 30> MusicMessage;

struct MusicSync {
    MusicMessage message;
    uint32_t     at;
    bool         delivered;

    uint32_t id() const {
        return message[0] | message[1] << 8 | message[2] << 16 | (uint32_t)message[3] << 24;
    }
    uint16_t age() const {
        return message[4] | message[5] << 8;
    }
};
static std::vector<MusicSync> music_syncs;
static slave_callback_t       music_callback;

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
    if (transaction_id == LIGHTING_SYNC) {
        sync_callback = callback;
    } else if (transaction_id == LIGHTING_MUSIC_SYNC) {
        music_callback = callback;
    } else {
        ADD_FAILURE() << "unknown transaction " << +transaction_id;
    }
}

extern "C" bool transaction_rpc_exec(int8_t transaction_id, uint8_t size, const void* data, uint8_t reply_size, void* reply) {
    EXPECT_TRUE(connected) << "a message was sent with the halves apart";
    EXPECT_EQ(reply_size, 1);
    EXPECT_LE(size, RPC_M2S_BUFFER_SIZE);
    if (transaction_id == LIGHTING_MUSIC_SYNC) {
        EXPECT_EQ(size, sizeof(MusicMessage));
        MusicSync sync{{}, timer_read32(), delivers && answers};
        memcpy(sync.message.data(), data, std::min<size_t>(size, sizeof(MusicMessage)));
        music_syncs.push_back(sync);
    } else {
        EXPECT_EQ(transaction_id, LIGHTING_SYNC);
        EXPECT_EQ(size, sizeof(uint16_t));
        uint16_t elapsed;
        memcpy(&elapsed, data, sizeof(elapsed));
        syncs.push_back({elapsed, delivers && answers});
    }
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
        // A test that played music leaves it stopped and faded out for the next.
        if (!cold()) {
            host_sends(wml(false));
            idle_for(MUSIC_FADE_MS + 3 * frame_ms);
        }
        music_syncs.clear();
    }

    // The host's music report: the first 32 bytes of the Wooting's version 2 report.
    typedef std::array<uint8_t, 32> Report;
    typedef std::array<uint8_t, MUSIC_BANDS> Bands;

    static Report wml(bool playing, Bands bands = {}, bool art = false, rgb_t a = {}, rgb_t b = {}) {
        Report r{'W', 'M', 'L', 2, (uint8_t)((playing ? 0x01 : 0) | (art ? 0x02 : 0))};
        if (art) {
            r[6] = a.r, r[7] = a.g, r[8] = a.b, r[9] = b.r, r[10] = b.g, r[11] = b.b;
        }
        std::copy(bands.begin(), bands.end(), r.begin() + 12);
        return r;
    }

    static Bands flat(uint8_t energy) {
        Bands bands;
        bands.fill(energy);
        return bands;
    }

    // As QMK's raw_hid_task hands it a report from the host.
    void host_sends(Report report, uint8_t length = 32) {
        uint8_t buffer[64] = {};
        std::copy(report.begin(), report.end(), buffer);
        raw_hid_receive(buffer, length);
    }

    // The host sends `report` with each of its frames, 30 a second, for `ms`.
    void plays(const Report& report, unsigned ms) {
        for (unsigned t = 0; t < ms; t += 33) {
            host_sends(report);
            idle_for(std::min(33u, ms - t));
        }
    }

    // LIGHTING_MUSIC_SYNC arriving on the other half; whether it answered 1.
    bool hears_music(const uint8_t* message, uint8_t size) {
        EXPECT_NE(music_callback, nullptr) << "keyboard_post_init_user did not register LIGHTING_MUSIC_SYNC";
        if (!music_callback) {
            return false;
        }
        uint8_t buffer[RPC_M2S_BUFFER_SIZE] = {};
        uint8_t answer                      = 0xAA;
        memcpy(buffer, message, size);
        music_callback(size, buffer, sizeof(answer), &answer);
        EXPECT_TRUE(answer == 0 || answer == 1) << "the answer was left unset";
        return answer == 1;
    }

    static MusicMessage message(uint32_t id, uint16_t age, const Report& report) {
        MusicMessage m{(uint8_t)id, (uint8_t)(id >> 8), (uint8_t)(id >> 16), (uint8_t)(id >> 24), (uint8_t)age, (uint8_t)(age >> 8)};
        std::copy(report.begin() + 4, report.begin() + 28, m.begin() + 6);
        return m;
    }

    bool hears_music(const MusicMessage& m) {
        return hears_music(m.data(), m.size());
    }

    // An id no earlier message used, as the half with USB numbers its reports.
    static uint32_t fresh_id() {
        static uint32_t id = 0x40000000;
        return ++id;
    }

    // The other half hears `report` with each of the host's frames for `ms`.
    void hears_plays(const Report& report, unsigned ms) {
        for (unsigned t = 0; t < ms; t += 33) {
            EXPECT_TRUE(hears_music(message(fresh_id(), 0, report)));
            idle_for(std::min(33u, ms - t));
        }
    }

    // The noise at speed 0, as every LED shows it with no music.
    Frame noise_frame() {
        lighting_led_t leds[RGB_MATRIX_LED_COUNT];
        lighting_board_layout(leds);
        Frame frame{};
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            frame[i] = split_pwm(noise_blend(gold, violet, noise_amount_at(0, leds[i].row, leds[i].col, NOISE_SCALE)));
        }
        return frame;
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
