#pragma once

// Stock's interrupt IN endpoint 0x81 asks for a 4 ms interval.
#define USB_POLLING_INTERVAL_MS 4

// One-shot release re-enters process_record() from process_action(), the one
// recursion in QMK's key path. No key here is one-shot, and without recursion
// the tests can bound the stack.
#define NO_ACTION_ONESHOT

// The backlight's PWM at full brightness, out of 255, as every board sets
// LIGHTING_POWER_LIMIT: the Corne's and Lulu's 110, a little above stock's
// level 1 (85). Dimming goes through stock_rgb.h's curve below it, as on the
// other keyboards.
#define LIGHTING_POWER_LIMIT 110
