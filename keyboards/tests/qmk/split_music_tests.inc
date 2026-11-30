// The music tests every split board shares, after split_lighting_tests.inc.
// The host writes to the half with USB, which hands the report to the other
// half; either half can be the one with USB. The noise holds still at speed
// 0, so only the music moves.

class SplitMusic : public SplitLighting {
   protected:
    // The longest the half with USB takes to hand a report on, at 30 a second.
    static constexpr unsigned sync_ms = 1000 / 30 + 2;

    void SetUp() override {
        SplitLighting::SetUp();
        rgb_matrix_set_speed_noeeprom(0);
        restart();
        settle();
        music_syncs.clear();
    }

    void TearDown() override {
        rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
        SplitLighting::TearDown();
    }

    // The latest report this half has, as lighting.c gets it.
    music_report_t board_music() {
        music_report_t report{};
        EXPECT_TRUE(lighting_board_music(&report)) << "no music report";
        return report;
    }

    // The LEDs of a half at the board's outer edge or by its middle, and its highest and lowest key LEDs.
    std::vector<uint8_t> edge(bool left, bool outer) {
        uint8_t edge_x = 0;
        for (uint8_t i : half_leds(left)) {
            uint8_t x = g_led_config.point[i].x;
            if (i == half_leds(left).front() || (outer == left ? x < edge_x : x > edge_x)) {
                edge_x = x;
            }
        }
        std::vector<uint8_t> found;
        for (uint8_t i : half_leds(left)) {
            if (g_led_config.point[i].x == edge_x) {
                found.push_back(i);
            }
        }
        return found;
    }

    static bool is_key(uint8_t led) {
        for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
            for (uint8_t col = 0; col < MATRIX_COLS; col++) {
                if (g_led_config.matrix_co[row][col] == led) {
                    return true;
                }
            }
        }
        return false;
    }

    uint8_t key_at(bool left, bool top) {
        uint8_t best = NO_LED;
        for (uint8_t i : half_leds(left)) {
            if (is_key(i) && (best == NO_LED || (top ? g_led_config.point[i].y < g_led_config.point[best].y : g_led_config.point[i].y > g_led_config.point[best].y))) {
                best = i;
            }
        }
        return best;
    }

    // Every report a host must not get through, each one byte off a valid one, and that byte.
    struct Malformed {
        const char* why;
        Report      report;
        size_t      at;
    };

    std::vector<Malformed> malformed() {
        Report                 art = wml(true, flat(200), true, {255, 0, 0}, {0, 0, 255});
        std::vector<Malformed> bad;
        auto                   off = [&](const char* why, Report r, size_t at, uint8_t value) {
            r[at] = value;
            bad.push_back({why, r, at});
        };
        off("another magic", art, 0, 'X');
        off("another magic", art, 2, 'm');
        off("version 1", art, 3, 1);
        off("version 3", art, 3, 3);
        off("an unknown flag", art, 4, 0x07);
        off("an unknown flag alone", wml(false), 4, 0x80);
        off("art without playing", wml(false), 4, 0x02);
        off("byte 5 set", art, 5, 1);
        off("byte 28 set", art, 28, 1);
        off("byte 31 set", art, 31, 0xFF);
        off("colour A without art", wml(true, flat(200)), 6, 1);
        off("colour B without art", wml(true, flat(200)), 11, 1);
        off("a stop with a band", wml(false), 12, 1);
        off("a stop with the last band", wml(false), 27, 1);
        off("a stop with colour", wml(false), 8, 1);
        return bad;
    }
};

TEST_F(SplitMusic, TheRawHidInterfaceIsTheWootingsGamingUsage) {
#ifndef RAW_ENABLE
    ADD_FAILURE() << "the keymap's rules.mk has to enable Raw HID";
#endif
    EXPECT_EQ(RAW_USAGE_PAGE, 0xFF57);
    EXPECT_EQ(RAW_USAGE_ID, 0x02);
}

TEST_F(SplitMusic, TheHalfWithUsbShowsTheMusicAndHandsItOn) {
    Report report = wml(true, flat(255), true, {255, 0, 0}, {0, 0, 255});
    host_sends(report);
    ASSERT_TRUE(board_music().playing);
    idle_for(sync_ms);
    ASSERT_EQ(music_syncs.size(), 1u);
    EXPECT_TRUE(std::equal(report.begin() + 4, report.begin() + 28, music_syncs[0].message.begin() + 6)) << "not bytes 4 to 27 of the report";
    EXPECT_LE(music_syncs[0].age(), 1);
    // A band only rises once two reports agree, so the host keeps playing.
    Frame noise = noise_frame();
    plays(report, MUSIC_FADE_MS + 3 * frame_ms);
    Frame lit = flushed;
    for (uint8_t i : half_leds(true)) {
        EXPECT_FALSE(lit[i] == black) << "LED " << +i << " is dark at full energy";
        EXPECT_FALSE(lit[i] == noise[i]) << "LED " << +i << " still shows the noise";
    }
}

TEST_F(SplitMusic, MalformedReportsAreIgnoredAndKeepTheLastGoodOne) {
    Report good = wml(true, flat(90));
    host_sends(good);
    idle_for(100);
    music_report_t before = board_music();
    uint32_t       id     = music_syncs.back().id();
    for (const Malformed& bad : malformed()) {
        SCOPED_TRACE(bad.why);
        host_sends(bad.report);
        music_report_t now = board_music();
        EXPECT_EQ(now.at, before.at);
        EXPECT_EQ(now.playing, before.playing);
        EXPECT_EQ(now.art, before.art);
        EXPECT_TRUE(std::equal(now.bands, now.bands + MUSIC_BANDS, before.bands));
        run_one_scan_loop();
    }
    for (uint8_t length : {0, 1, 31, 33, 64}) {
        SCOPED_TRACE(testing::Message() << length << " bytes");
        host_sends(good, length);
        EXPECT_EQ(board_music().at, before.at);
    }
    idle_for(100);
    for (const MusicSync& sync : music_syncs) {
        EXPECT_EQ(sync.id(), id) << "a malformed report was handed on";
    }
}

TEST_F(SplitMusic, TheHalfWithoutUsbIgnoresRawHid) {
    host_sends(wml(false));
    music_report_t before = board_music();
    master                = false;
    host_sends(wml(true, flat(200)));
    EXPECT_FALSE(board_music().playing);
    EXPECT_EQ(board_music().at, before.at);
}

TEST_F(SplitMusic, ReportsGoToTheOtherHalfAtMost30TimesASecondAndAlwaysTheLatest) {
    // A host far faster than its 30 frames a second: a new report every millisecond.
    uint32_t start = timer_read32();
    for (unsigned t = 0; t < 1000; t++) {
        Bands bands{};
        bands[0] = t & 0xFF;
        bands[1] = t >> 8;
        host_sends(wml(true, bands));
        run_one_scan_loop();
    }
    idle_for(sync_ms);
    ASSERT_GE(music_syncs.size(), 28u);
    EXPECT_LE(music_syncs.size(), 31u);
    for (size_t k = 1; k < music_syncs.size(); k++) {
        EXPECT_GE(music_syncs[k].at - music_syncs[k - 1].at, 1000u / 30) << "two messages within a 30th of a second";
        EXPECT_GT(music_syncs[k].id(), music_syncs[k - 1].id());
    }
    // Each message carries the report the host sent last before it.
    for (const MusicSync& sync : music_syncs) {
        if (sync.at - start >= 1000) {
            continue;
        }
        unsigned t = sync.message[6 + 8] | sync.message[6 + 9] << 8;
        EXPECT_EQ(t, sync.at - start) << "a message carried a stale report";
        EXPECT_EQ(sync.age(), 0);
    }
    const MusicSync& last = music_syncs.back();
    EXPECT_EQ(last.message[6 + 8] | last.message[6 + 9] << 8, 999) << "the last report never got through";
}

TEST_F(SplitMusic, TheHalfWithUsbSendsHeartbeatsWhilePlayingAndStopsAtTheTimeout) {
    host_sends(wml(true, flat(120)));
    idle_for(MUSIC_TIMEOUT_MS + 1000);
    ASSERT_GE(music_syncs.size(), 6u);
    EXPECT_LE(music_syncs.size(), 8u);
    for (size_t k = 0; k < music_syncs.size(); k++) {
        EXPECT_EQ(music_syncs[k].id(), music_syncs[0].id()) << "a heartbeat is the same report";
        EXPECT_NEAR(music_syncs[k].age(), music_syncs[k].at - music_syncs[0].at, 1);
        EXPECT_LE(music_syncs[k].age(), MUSIC_TIMEOUT_MS) << "a heartbeat after the music timed out";
        if (k) {
            EXPECT_NEAR(music_syncs[k].at - music_syncs[k - 1].at, 250, 2);
        }
    }
    size_t sent = music_syncs.size();
    host_sends(wml(false));
    idle_for(2000);
    ASSERT_EQ(music_syncs.size(), sent + 1) << "a stop goes once, with no heartbeat";
    EXPECT_EQ(music_syncs.back().message[6], 0);
}

TEST_F(SplitMusic, AFailedOrUnansweredMessageIsRetriedAt30HzUntilAnswered) {
    for (bool lost : {true, false}) {
        SCOPED_TRACE(lost ? "the message is lost" : "the other half has no callback yet");
        music_syncs.clear();
        delivers = !lost;
        answers  = false;
        host_sends(wml(false));
        idle_for(1000);
        EXPECT_GE(music_syncs.size(), 28u);
        EXPECT_LE(music_syncs.size(), 30u);
        delivers = answers = true;
        idle_for(100);
        EXPECT_TRUE(music_syncs.back().delivered);
        size_t sent = music_syncs.size();
        idle_for(1000);
        EXPECT_EQ(music_syncs.size(), sent) << "sent again after it got through";
    }
}

TEST_F(SplitMusic, TheHalfWithUsbHandsTheMusicOnAgainAfterReconnecting) {
    host_sends(wml(true, flat(150)));
    idle_for(100);
    uint32_t id = music_syncs.back().id();
    connected   = false;
    music_syncs.clear();
    idle_for(600);
    EXPECT_TRUE(music_syncs.empty());
    connected = true;
    idle_for(sync_ms);
    ASSERT_EQ(music_syncs.size(), 1u);
    EXPECT_EQ(music_syncs[0].id(), id);
    EXPECT_NEAR(music_syncs[0].age(), 700, sync_ms);
}

TEST_F(SplitMusic, BothHalvesDrawTheSameMusicFromTheSameReport) {
    Report report = wml(true, flat(170), true, {255, 120, 0}, {0, 80, 255});
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        master = true;
        plays(report, 600);
        Frame with_usb = flushed;
        host_sends(wml(false));
        idle_for(MUSIC_FADE_MS + 3 * frame_ms);
        EXPECT_TRUE(half_shows(left, flushed, noise_frame())) << "not back to the noise after a stop";
        master = false;
        hears_plays(report, 600);
        EXPECT_TRUE(half_shows(left, flushed, with_usb)) << "the other half draws it differently";
        EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(false))));
        idle_for(MUSIC_FADE_MS + 3 * frame_ms);
        EXPECT_TRUE(half_shows(left, flushed, noise_frame())) << "not back to the noise after a stop";
        master = true;
    }
}

TEST_F(SplitMusic, TheOtherHalfTakesTheLatestOfSeveralMessages) {
    master = false;
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(true, flat(10)))));
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(true, flat(20)))));
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(true, flat(30)))));
    run_one_scan_loop();
    EXPECT_EQ(board_music().bands[0], 30);
    // A message every loop is still taken.
    for (uint8_t energy = 40; energy < 60; energy++) {
        EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(true, flat(energy)))));
        run_one_scan_loop();
        EXPECT_EQ(board_music().bands[0], energy);
    }
}

TEST_F(SplitMusic, TheOtherHalfRejectsMalformedMessages) {
    master = false;
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, wml(true, flat(77)))));
    run_one_scan_loop();
    music_report_t before = board_music();
    // The message carries bytes 4 to 27, which the other half checks again.
    for (const Malformed& bad : malformed()) {
        if (bad.at < 4 || bad.at >= 28) {
            continue;
        }
        SCOPED_TRACE(bad.why);
        EXPECT_FALSE(hears_music(message(fresh_id(), 0, bad.report)));
        run_one_scan_loop();
        EXPECT_EQ(board_music().at, before.at);
        EXPECT_EQ(board_music().bands[0], 77);
    }
    MusicMessage good = message(fresh_id(), 0, wml(true, flat(200)));
    for (uint8_t size : {0, 6, 29, 31, 32}) {
        SCOPED_TRACE(testing::Message() << size << " bytes");
        EXPECT_FALSE(hears_music(good.data(), size));
        run_one_scan_loop();
        EXPECT_EQ(board_music().bands[0], 77);
    }
}

TEST_F(SplitMusic, TheOtherHalfExpiresTheMusicWhenTheHalfWithUsbDoes) {
    master        = false;
    Frame  noise  = noise_frame();
    Report report = wml(true, flat(255));
    // A report the half with USB heard 1400 ms ago has 100 ms left.
    EXPECT_TRUE(hears_music(message(fresh_id(), MUSIC_TIMEOUT_MS - 100, report)));
    EXPECT_FALSE(half_shows(true, after(60), noise)) << "a live report does not show";
    EXPECT_TRUE(half_shows(true, after(40 + MUSIC_FADE_MS + 3 * frame_ms), noise)) << "not faded out at the timeout";
    // One that timed out already never shows.
    EXPECT_TRUE(hears_music(message(fresh_id(), MUSIC_TIMEOUT_MS + 1, report)));
    recording = true;
    recorded.clear();
    idle_for(MUSIC_FADE_MS);
    recording = false;
    for (const Frame& frame : recorded) {
        EXPECT_TRUE(half_shows(true, frame, noise)) << "an expired report showed";
    }
}

TEST_F(SplitMusic, AHeartbeatKeepsItsReportsDateAndANewIdDoesNot) {
    master        = false;
    Frame    noise  = noise_frame();
    Report   report = wml(true, flat(255));
    uint32_t id     = fresh_id();
    EXPECT_TRUE(hears_music(message(id, 0, report)));
    idle_for(1000);
    EXPECT_TRUE(hears_music(message(id, 1000, report)));
    idle_for(1000);
    EXPECT_TRUE(hears_music(message(id, 0, report))) << "a resend that lost its age";
    EXPECT_TRUE(half_shows(true, after(MUSIC_FADE_MS + 3 * frame_ms), noise)) << "a heartbeat moved the report's date on";
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, report)));
    idle_for(1000);
    EXPECT_TRUE(hears_music(message(fresh_id(), 0, report)));
    EXPECT_FALSE(half_shows(true, after(1000), noise)) << "a new report did not keep the music going";
}

TEST_F(SplitMusic, BassIsAtTheLeftEdgeAndTrebleAtTheRightOnEitherHalfWithUsb) {
    Bands bass{}, treble{};
    bass[0] = bass[1] = 255;
    treble[MUSIC_BANDS - 1] = treble[MUSIC_BANDS - 2] = 255;
    for (bool usb_left : {true, false}) {
        for (bool left : {true, false}) {
            SCOPED_TRACE(testing::Message() << (left ? "left half" : "right half") << ", USB on the " << (usb_left ? "left" : "right"));
            half(left);
            master = left == usb_left;
            for (bool low : {true, false}) {
                SCOPED_TRACE(low ? "bass" : "treble");
                if (master) {
                    plays(wml(true, low ? bass : treble), 600);
                } else {
                    hears_plays(wml(true, low ? bass : treble), 600);
                }
                bool lit_side = low == left;
                int  lit      = 0;
                for (uint8_t i : edge(left, true)) {
                    lit += !(flushed[i] == black);
                    if (!lit_side) {
                        EXPECT_EQ(flushed[i], black) << "LED " << +i << " at the far edge from the music is lit";
                    }
                }
                if (lit_side) {
                    EXPECT_GT(lit, 0) << "nothing lit at the edge the music is at";
                }
            }
            master = true;
            host_sends(wml(false));
            idle_for(MUSIC_FADE_MS + 3 * frame_ms);
        }
    }
}

TEST_F(SplitMusic, TheMusicRisesFromTheBottomOfEachHalfByWhereItsLedsSit) {
    // 180 out of 255 stands at about half the board's height.
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        plays(wml(true, flat(180)), 600);
        uint8_t top = key_at(left, true), bottom = key_at(left, false);
        ASSERT_NE(top, NO_LED);
        EXPECT_EQ(flushed[top], black) << "the top key LED " << +top << " is lit by music at half height";
        EXPECT_FALSE(flushed[bottom] == black) << "the bottom key LED " << +bottom << " is dark";
        // Every LED, key or not, follows the contour where it sits: lit below half height, dark above.
        for (uint8_t i : half_leds(left)) {
            uint8_t y = g_led_config.point[i].y;
            if (y >= 56) {
                EXPECT_FALSE(flushed[i] == black) << "LED " << +i << " near the bottom is dark";
            } else if (y <= 8) {
                EXPECT_EQ(flushed[i], black) << "LED " << +i << " near the top is lit";
            }
        }
        plays(wml(true, flat(0)), 400);
        EXPECT_TRUE(half_shows(left, flushed, Frame{})) << "silence leaves an LED lit";
        plays(wml(true, flat(255)), 400);
        for (uint8_t i : half_leds(left)) {
            EXPECT_FALSE(flushed[i] == black) << "LED " << +i << " is dark at full energy";
        }
        host_sends(wml(false));
        idle_for(MUSIC_FADE_MS + 3 * frame_ms);
    }
}

TEST_F(SplitMusic, FnCapsLockTrailsAndTheRevealDrawOverTheMusic) {
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    Report report = wml(true, flat(0));
    plays(report, 400);
    ASSERT_TRUE(half_shows(true, flushed, Frame{}));
    press(fn());
    host_sends(report);
    Frame fn_frame = after(3 * frame_ms);
    for (uint8_t i : half_leds(true)) {
        EXPECT_EQ(fn_frame[i], split_pwm(leds[i].fn)) << "LED " << +i << " is not the Fn layer";
    }
    release(fn());
    led_t host_leds{};
    host_leds.caps_lock = true;
    driver.set_leds(host_leds.raw);
    host_sends(report);
    uint8_t caps = g_led_config.matrix_co[LIGHTING_CAPS_ROW][LIGHTING_CAPS_COL];
    EXPECT_EQ(after(3 * frame_ms)[caps], split_pwm(white));
    driver.set_leds(0);
    KeymapKey g = key(KC_G);
    tap(g);
    host_sends(report);
    EXPECT_EQ(after(3 * frame_ms)[led(g)], split_pwm(cyan)) << "no trail over the music";
    // The music lights every LED, which the reveal still brings in one at a time.
    plays(wml(true, flat(255)), 400);
    next_frame();
    host_sends(wml(true, flat(255)));
    lighting_reveal_from(0);
    expect_reveal(half_leds(true));
}

TEST_F(SplitMusic, BothHalvesGoDarkWhileTheHostSleepsWithMusicPlaying) {
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        plays(wml(true, flat(255)), 400);
        rgb_matrix_set_suspend_state(true);
        host_sends(wml(true, flat(255)));
        EXPECT_TRUE(half_shows(left, after(100), Frame{}));
        rgb_matrix_set_suspend_state(false);
        idle_for(3 * frame_ms);
    }
}

TEST_F(SplitMusic, NoChannelGoesPastThePowerLimitWithMusic) {
    recording = true;
    for (bool left : {true, false}) {
        half(left);
        plays(wml(true, flat(255), true, {255, 255, 255}, {255, 0, 0}), 400);
        plays(wml(true, flat(255), true, {0, 255, 255}, {0, 0, 255}), 400);
        plays(wml(true, flat(255)), 400);
    }
    recording = false;
    int highest = 0;
    for (const Frame& frame : recorded) {
        for (rgb_t c : frame) {
            highest = std::max({highest, (int)c.r, (int)c.g, (int)c.b});
        }
    }
    EXPECT_LE(highest, LIGHTING_POWER_LIMIT);
    EXPECT_GT(highest, 0);
}
