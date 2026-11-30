#pragma once

/*
 * What split_lighting.c needs from QMK's split transport. Each half draws its
 * own LEDs. QMK sends the Fn layer, the host's keyboard LEDs and the last
 * input from either half to the other half when they change, and again every
 * 100 ms; RGB_MATRIX_SPLIT, which the board sets, sends the mode and suspend
 * the same way, and the timer every 100 ms. The half with USB keeps scanning,
 * and so keeps the transport running, while the host sleeps. LIGHTING_SYNC is
 * one message from the half with USB to the other, when the power-on reveal
 * starts and when the halves reconnect. LIGHTING_MUSIC_SYNC carries the
 * host's latest music report the same way, at most 30 times a second.
 */
#define SPLIT_LAYER_STATE_ENABLE
#define SPLIT_LED_STATE_ENABLE
#define SPLIT_ACTIVITY_ENABLE
#define SPLIT_TRANSACTION_IDS_USER LIGHTING_SYNC, LIGHTING_MUSIC_SYNC

/*
 * The host's music shows as a spectrum, as music.h describes. The host
 * writes it to the half with USB as a QMK Raw HID report on the Wooting's
 * gaming usage, and LIGHTING_MUSIC_SYNC hands the latest to the other half,
 * as split_lighting.c describes.
 */
#define LIGHTING_MUSIC
#define RAW_USAGE_PAGE 0xFF57
#define RAW_USAGE_ID 0x02

/* The half with USB starts the reveal on both halves at once. */
#define LIGHTING_REVEAL_WAITS

/* Both halves go dark while the host sleeps. The Corne's info.json already asks for this. */
#ifndef RGB_MATRIX_SLEEP
#    define RGB_MATRIX_SLEEP
#endif

/*
 * The brightness setting runs to 255, as on the Wooting. The board's
 * info.json sets a lower maximum, which QMK includes before this file.
 * The power limit in stock_rgb.h caps what the LEDs get instead.
 */
#undef RGB_MATRIX_MAXIMUM_BRIGHTNESS
#define RGB_MATRIX_MAXIMUM_BRIGHTNESS 255

/* The most PWM any LED channel gets, out of 255; the earlier noise effect on the split boards ran at this. */
#define LIGHTING_POWER_LIMIT 110
