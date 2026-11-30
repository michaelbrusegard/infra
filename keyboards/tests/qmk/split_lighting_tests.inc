// The lighting tests every split board shares. The board's test_keymap.cpp
// defines SplitLighting, a SplitTest with fn(), and includes this file.

TEST_F(SplitLighting, TheOtherHalfRevealsWithTheHalfWithUsb) {
    master = false;
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        next_frame();
        hear(0);
        expect_reveal(half_leds(left));
    }
}

TEST_F(SplitLighting, TheOtherHalfJoinsARevealWhereItIs) {
    master = false;
    settle();
    hear(UINT16_MAX);
    Frame lit = after(3 * frame_ms);
    for (uint8_t i : half_leds(true)) {
        EXPECT_FALSE(lit[i] == black) << "LED " << +i << " is dark after joining a finished reveal";
    }
    hear(reveal_ms() / 2);
    Frame midway = after(3 * frame_ms);
    int   shown  = 0;
    for (uint8_t i : half_leds(true)) {
        shown += !(midway[i] == black);
    }
    EXPECT_GT(shown, (int)half_leds(true).size() / 4);
    EXPECT_LT(shown, (int)half_leds(true).size() * 3 / 4);
    finish_reveal();
}

TEST_F(SplitLighting, TheHalfWithUsbTellsTheOtherHalfOnceAndAgainAfterReconnecting) {
    settle();
    idle_for(2000);
    EXPECT_TRUE(syncs.empty()) << "LIGHTING_SYNC is sent while nothing changed";
    connected = false;
    idle_for(500);
    connected = true;
    idle_for(2000);
    ASSERT_EQ(syncs.size(), 1u);
    EXPECT_EQ(syncs[0].elapsed, UINT16_MAX) << "the reveal is over, which the message should say";
}

TEST_F(SplitLighting, AFailedOrUnansweredSyncIsRetriedEvery100Ms) {
    for (bool lost : {true, false}) {
        SCOPED_TRACE(lost ? "the message is lost" : "the other half has no callback yet");
        settle();
        connected = false;
        idle_for(10);
        connected = true;
        delivers  = !lost;
        answers   = false;
        idle_for(1000);
        EXPECT_GE(syncs.size(), 9u);
        EXPECT_LE(syncs.size(), 11u);
        delivers = true;
        answers  = true;
        idle_for(1000);
        EXPECT_TRUE(syncs.back().delivered);
        size_t sent = syncs.size();
        idle_for(1000);
        EXPECT_EQ(syncs.size(), sent) << "LIGHTING_SYNC is sent again after it got through";
    }
}

TEST_F(SplitLighting, EachHalfDrawsTheNoiseWhereItsLedsSit) {
    rgb_matrix_set_speed_noeeprom(0);
    restart();
    settle();
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        Frame frame = after(3 * frame_ms);
        for (uint8_t i : half_leds(left)) {
            rgb_t noise = noise_blend(gold, violet, noise_amount_at(0, leds[i].row, leds[i].col, NOISE_SCALE));
            EXPECT_EQ(frame[i], split_pwm(noise)) << "LED " << +i;
        }
    }
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
}

TEST_F(SplitLighting, TheNoiseRunsAcrossBothHalvesAsTheyStand) {
    // Each half's matrix has column 0 at its outer edge and the right half's
    // rows below the left's. Along a row the noise has to run from the left
    // edge to the right one, with the halves next to each other.
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    uint8_t  rows = MATRIX_ROWS / 2;
    uint16_t top  = UINT16_MAX;
    for (uint8_t row = 0; row < rows; row++) {
        std::vector<uint8_t> along;
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            if (g_led_config.matrix_co[row][col] != NO_LED) {
                along.push_back(g_led_config.matrix_co[row][col]);
            }
        }
        size_t left = along.size();
        for (int col = MATRIX_COLS - 1; col >= 0; col--) {
            if (g_led_config.matrix_co[row + rows][col] != NO_LED) {
                along.push_back(g_led_config.matrix_co[row + rows][col]);
            }
        }
        ASSERT_GT(left, 0u);
        ASSERT_GT(along.size(), left);
        SCOPED_TRACE(testing::Message() << "matrix row " << +row);
        for (size_t k = 1; k < along.size(); k++) {
            EXPECT_GT(leds[along[k]].col, leds[along[k - 1]].col) << "LED " << +along[k] << " is not right of LED " << +along[k - 1];
        }
        EXPECT_LT(leds[along[left]].col - leds[along[left - 1]].col, 4 * 16) << "the halves are apart";
        for (uint8_t i : along) {
            top = std::min(top, leds[i].row);
        }
    }
    EXPECT_EQ(top, LIGHTING_TOP_ROW * 16);
    uint16_t widest = 0;
    for (const lighting_led_t& led : leds) {
        widest = std::max(widest, led.col);
    }
    EXPECT_EQ(widest, LIGHTING_WIDTH);
}

TEST_F(SplitLighting, KeysTrailOnTheirOwnHalf) {
    rgb_matrix_set_speed_noeeprom(0);
    restart();
    settle();
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        KeymapKey k = key(left ? KC_G : KC_H);
        tap(k);
        Frame lit = after(3 * frame_ms);
        EXPECT_EQ(lit[led(k)], split_pwm(cyan));
        idle_for(10000);
        EXPECT_FALSE(after(3 * frame_ms)[led(k)] == split_pwm(cyan)) << "the trail did not fade";
    }
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
}

TEST_F(SplitLighting, NoChannelGoesPastThePowerLimit) {
    settle();
    recording = true;
    for (bool left : {true, false}) {
        half(left);
        for (uint16_t code : {KC_A, KC_S, KC_D, KC_F, KC_H, KC_J, KC_K, KC_L}) {
            tap(key(code));
        }
        idle_for(300);
        press(fn());
        idle_for(300);
        release(fn());
        idle_for(1000);
    }
    recording = false;
    ASSERT_GT(recorded.size(), 50u);
    int highest = 0;
    for (const Frame& frame : recorded) {
        for (rgb_t c : frame) {
            highest = std::max({highest, (int)c.r, (int)c.g, (int)c.b});
        }
    }
    EXPECT_EQ(LIGHTING_POWER_LIMIT, 110);
    EXPECT_EQ(highest, 110) << "white and cyan trails reach the limit and nothing passes it";
}

TEST_F(SplitLighting, BrightnessRunsTo255AsOnTheWootingAndStartsThere) {
    // The board's info.json sets a lower maximum, which the keymap's config.h has to replace.
    EXPECT_EQ(RGB_MATRIX_MAXIMUM_BRIGHTNESS, 255);
    EXPECT_EQ(rgb_matrix_get_val(), 255);
    rgb_matrix_set_speed_noeeprom(0);
    restart();
    settle();
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    hsv_t hsv = rgb_matrix_get_hsv();
    rgb_matrix_sethsv_noeeprom(hsv.h, hsv.s, 128);
    Frame frame = after(3 * frame_ms);
    for (uint8_t i : half_leds(true)) {
        rgb_t noise = noise_blend(gold, violet, noise_amount_at(0, leds[i].row, leds[i].col, NOISE_SCALE));
        EXPECT_EQ(frame[i], split_pwm(noise, 128)) << "LED " << +i << " is not the noise at half brightness";
    }
    rgb_matrix_sethsv_noeeprom(hsv.h, hsv.s, 255);
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
}

TEST_F(SplitLighting, AHeldKeyCountsAsInputOnTheOtherHalf) {
    // The other half only hears when the last input was, which a held key does not change.
    settle();
    KeymapKey g = key(KC_G);
    press(g);
    idle_for(5000);
    EXPECT_LT(last_input_activity_elapsed(), 1000u + 2 * frame_ms);
    release(g);
    idle_for(5000);
    EXPECT_GE(last_input_activity_elapsed(), 5000u);
}

TEST_F(SplitLighting, DimsLikeTheWootingAndWakesFromEitherHalf) {
    rgb_matrix_set_speed_noeeprom(0);
    Frame bright = restart();
    settle();
    bright = after(3 * frame_ms);
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "a key on the left half" : "a key on the right half");
        half(left);
        bright = after(3 * frame_ms);
        advance_time(dim_ms + 3000 - last_input_activity_elapsed());
        idle_for(2200);
        Frame dimmed = flushed;
        uint8_t i    = half_leds(left)[3];
        EXPECT_LT(dimmed[i].b + dimmed[i].r, bright[i].b + bright[i].r) << "not dimmed";
        tap(key(left ? KC_A : KC_L));
        idle_for(700);
        EXPECT_EQ(flushed[i], bright[i]) << "not back after input";
    }
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
}

TEST_F(SplitLighting, TheNoiseIsTheSharedTimersSoTheHalvesAgree) {
    // Each half takes the phase from the timer QMK keeps in step, so a frame
    // depends only on when it is drawn, not on when the half started or on Fn.
    settle();
    set_time(1000000);
    last_matrix_activity_trigger();
    press(fn());
    idle_for(700);
    release(fn());
    restart();
    uint32_t drawn = timer_read32();
    Frame    frame = after(0);
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    bool found = false;
    for (uint32_t t = drawn - 4 * frame_ms; t <= drawn && !found; t++) {
        uint32_t phase = (uint32_t)(((uint64_t)t * NOISE_SPEED) >> 5);
        bool     all   = true;
        for (uint8_t i : half_leds(true)) {
            all &= frame[i] == split_pwm(noise_blend(gold, violet, noise_amount_at(phase, leds[i].row, leds[i].col, NOISE_SCALE)));
        }
        found = all;
    }
    EXPECT_TRUE(found) << "the frame is not the noise at the timer's phase";
}

// The board's fixture gives bootmagic_frame(), what each half shows before it jumps to the bootloader.
TEST_F(SplitLighting, BootmagicKeepsEepromAndLightsItsHalf) {
    for (bool left : {true, false}) {
        SCOPED_TRACE(left ? "left half" : "right half");
        half(left);
        eeconfig_update_handedness(left);
        Frame expected = bootmagic_frame(left);
        ASSERT_FALSE(half_shows(left, expected, Frame{})) << "the expected frame leaves the half dark";
        int      inits = driver_inits;
        uint32_t at    = timer_read32();
        bootmagic_reset_eeprom();
        EXPECT_EQ(driver_inits, inits + 1) << "the LED driver was not started";
        EXPECT_GE(timer_read32() - at, (uint32_t)RGB_MATRIX_LED_COUNT) << "did not wait for the frame to go out";
        for (uint8_t i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
            bool own = left == (i < split_at[0]);
            EXPECT_EQ(flushed[i], own ? expected[i] : black) << "LED " << +i;
        }
        EXPECT_TRUE(eeconfig_is_enabled()) << "EEPROM was erased";
        EXPECT_EQ(eeconfig_read_handedness(), left) << "the half forgot its side";
    }
}

TEST_F(SplitLighting, RolloverIsNKeyFromEveryBootWithoutWritingEeprom) {
    // An EEPROM from an earlier image, or one with N-key rollover saved off.
    keymap_config_t saved;
    eeconfig_read_keymap(&saved);
    keymap_config.nkro = false;
    eeconfig_update_keymap(&keymap_config);
    for (bool usb : {true, false}) {
        SCOPED_TRACE(usb ? "the half with USB" : "the other half");
        master             = usb;
        keymap_config.nkro = false;
        keyboard_post_init_user();
        EXPECT_TRUE(keymap_config.nkro);
        keymap_config_t stored;
        eeconfig_read_keymap(&stored);
        EXPECT_FALSE(stored.nkro) << "EEPROM was written";
    }
    eeconfig_update_keymap(&saved);
    settle();
}

TEST_F(SplitLighting, BothHalvesGoDarkWhileTheHostSleepsAndWakeWithoutAReveal) {
    settle();
    for (bool usb : {true, false}) {
        master = usb;
        for (bool left : {true, false}) {
            SCOPED_TRACE(testing::Message() << (left ? "left half" : "right half") << (usb ? " with USB" : " without USB"));
            half(left);
            idle_for(3 * frame_ms);
            // The half with USB sets it itself; QMK sends it to the other half.
            rgb_matrix_set_suspend_state(true);
            EXPECT_TRUE(half_shows(left, flushed, Frame{})) << "not dark at once";
            EXPECT_TRUE(half_shows(left, after(1000), Frame{}));
            rgb_matrix_set_suspend_state(false);
            Frame woke = after(3 * frame_ms);
            for (uint8_t i : half_leds(left)) {
                EXPECT_FALSE(woke[i] == black) << "LED " << +i << " is dark after waking";
            }
        }
    }
}

TEST_F(SplitLighting, TheKeyLeftOfALightsWhiteWhileCapsLockIsOn) {
    // The other half hears the host's LEDs through QMK's split transport.
#ifndef SPLIT_LED_STATE_ENABLE
    ADD_FAILURE() << "split_lighting_config.h has to send the host's LEDs to the other half";
#endif
    EXPECT_KEYCODE_EQ(base(LIGHTING_CAPS_ROW, LIGHTING_CAPS_COL + 1), KC_A);
    rgb_matrix_set_speed_noeeprom(0);
    restart();
    settle();
    lighting_led_t leds[RGB_MATRIX_LED_COUNT];
    lighting_board_layout(leds);
    uint8_t caps = g_led_config.matrix_co[LIGHTING_CAPS_ROW][LIGHTING_CAPS_COL];
    uint8_t fn   = led(this->fn());
    ASSERT_NE(caps, NO_LED);
    ASSERT_LT(caps, split_at[0]) << "the key is on the left half";
    Frame base = after(3 * frame_ms);
    auto  set_caps = [this](bool on) {
        led_t leds{};
        leds.caps_lock = on;
        driver.set_leds(leds.raw);
    };
    auto others_show = [&](const Frame& frame, const Frame& expected) {
        for (uint8_t i : half_leds(true)) {
            if (i != caps && i != fn && !(frame[i] == expected[i])) {
                return testing::AssertionFailure() << "LED " << +i << " is " << frame[i] << ", not " << expected[i];
            }
        }
        return testing::AssertionSuccess();
    };
    set_caps(true);
    Frame lit = after(3 * frame_ms);
    EXPECT_EQ(lit[caps], split_pwm(white));
    EXPECT_TRUE(others_show(lit, base));
    // As on the Wooting, the Fn palette covers it until Caps Lock changes.
    press(this->fn());
    EXPECT_EQ(after(3 * frame_ms)[caps], split_pwm(leds[caps].fn));
    set_caps(false);
    idle_for(3 * frame_ms);
    set_caps(true);
    EXPECT_EQ(after(3 * frame_ms)[caps], split_pwm(white)) << "not shown again when Caps Lock came on under Fn";
    release(this->fn());
    EXPECT_EQ(after(3 * frame_ms)[caps], split_pwm(white));
    set_caps(false);
    Frame unlit = after(3 * frame_ms);
    EXPECT_EQ(unlit[caps], base[caps]);
    EXPECT_TRUE(others_show(unlit, base));
    rgb_matrix_set_speed_noeeprom(NOISE_SPEED);
}
