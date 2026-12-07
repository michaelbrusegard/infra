// Holding Delete (sense 4, strobe 15) and Right (sense 2, strobe 15) together
// for BOOT_HOLD_MS enters the bootloader, like the key hold Wooting's
// bootloader reads. It works on the debounced matrix whatever the keymap puts
// on those keys; the hold keeps a quick Delete + Right while editing from
// triggering it. While both are down neither types: the second press
// releases the first key, and neither sends anything until both are up.
#include "quantum.h"
#include "it8252.h"
#include "dim.h"
#include "stock_rgb.h"
#include "gate.h"

#define BOOT_HOLD_MS 2000

// The white backlight: PWM channels 0-2 on GPA0-2, set up as stock's 0x9466
// does for prescaler group 1, then all three at LIGHTING_POWER_LIMIT (stock's
// own levels, from the ASUS 0xba command at 0xb6ae, are 0x55, 0xaa and 0xff).
// Stock keeps it dark until the EC reports the laptop's power state over
// SMBus; that is policy and left out, so the light stays on while the
// controller runs. GPC5 is the only GPIO stock's backlight code drives (high
// in S0 at 0xa460); whether it powers the LEDs is a guess.
//
// Brightness works as on the other keyboards, with keyboards/common's dim.h
// and stock_rgb.h: dim.h's idle factor (half after 5 of its 61 s minutes
// without a key, off after 10, back on the next key) goes through
// stock_rgb.h's gamma curve and is scaled to LIGHTING_POWER_LIMIT (config.h),
// the PWM at full brightness.
//
// The gate's watchdog resets a QMK that stops running the main loop or the
// suspend loop for 4 s, so both feed it. Both also doze until the next
// interrupt, at most the 1 ms tick, instead of looping flat out.

static dim_t    dim;
static uint32_t dim_frame;
static bool     suspended;

static uint8_t backlight_pwm(uint8_t factor) {
    return (uint8_t)(stock_rgb_pwm(255, factor) * LIGHTING_POWER_LIMIT / 255U);
}

static void backlight_set(uint8_t duty) {
    for (uint8_t ch = 0; ch < 3; ch++) {
        IT8252_REG8(0x00F01802u + ch) = duty;
    }
}

static void backlight_wake(void) {
    dim_init(&dim, last_input_activity_elapsed());
    dim_frame = timer_read32();
    backlight_set(backlight_pwm(255));
}

void keyboard_post_init_kb(void) {
    for (uint8_t ch = 0; ch < 3; ch++) {
        IT8252_REG8(0x00F01610u + ch) = 0x00;
    }
    IT8252_REG8(0x00F01823u) &= (uint8_t)~0x02u;
    IT8252_REG8(0x00F01840u) &= (uint8_t)~0x02u;
    IT8252_REG8(0x00F0180Bu) |= 0x02u;
    IT8252_REG8(0x00F01828u) = 0x00;
    IT8252_REG8(0x00F01827u) = 0x01;
    IT8252_REG8(0x00F01841u) = 0xFF;
    IT8252_REG8(0x00F0180Cu) = (uint8_t)((IT8252_REG8(0x00F0180Cu) & 0xC0u) | 0x15u);
    IT8252_REG8(0x00F016E6u) = 0xFF;
    IT8252_REG8(0x00F0185Au) = 0xFF;
    IT8252_REG8(0x00F01831u) = 0xFF;
    IT8252_REG8(0x00F01823u) |= 0x02u;
    backlight_wake();
    IT8252_REG8(0x00F01625u) = 0x40;
    IT8252_REG8(0x00F01603u) |= 0x20u;
    keyboard_post_init_user();
}

// The backlight goes dark while the host suspends the USB bus, as on QMK's
// other ports, and comes back at its level on resume. QMK calls the first
// repeatedly while suspended.
void suspend_power_down_kb(void) {
    it8252_watchdog_feed();
    suspended = true;
    backlight_set(0);
    suspend_power_down_user();
    it8252_idle();
}

void suspend_wakeup_init_kb(void) {
    suspended = false;
    backlight_wake();
    suspend_wakeup_init_user();
}

void housekeeping_task_kb(void) {
    it8252_watchdog_feed();
    if (!suspended) {
        uint32_t now     = timer_read32();
        uint32_t elapsed = now - dim_frame;
        dim_frame        = now;
        uint8_t factor   = dim_advance(&dim, last_input_activity_elapsed(), elapsed > UINT16_MAX ? UINT16_MAX : (uint16_t)elapsed);
        backlight_set(backlight_pwm(factor));
    }
    housekeeping_task_user();
    it8252_idle();
}

// The host sets the Kana lock LED, which nothing else uses, to report input
// the controller can't see: forte's touchpad. It counts as pointing-device
// activity, so dim.h brings the backlight back as it does for a key.
bool led_update_kb(led_t led_state) {
    if (led_state.kana) {
        set_activity_timestamps(last_matrix_activity_time(), last_encoder_activity_time(), timer_read32());
    }
    return led_update_user(led_state);
}

static bool     boot_holding;
static bool     boot_chord;
static uint32_t boot_since;

static bool boot_key(keypos_t key) {
    return key.col == 15 && (key.row == 4 || key.row == 2);
}

bool process_record_kb(uint16_t keycode, keyrecord_t *record) {
    if (boot_key(record->event.key)) {
        if (record->event.pressed && matrix_is_on(4, 15) && matrix_is_on(2, 15) && !boot_chord) {
            keypos_t other = {.col = 15, .row = record->event.key.row == 4 ? 2 : 4};
            unregister_code(keymap_key_to_keycode(layer_switch_get_layer(other), other));
            boot_chord = true;
            return false;
        }
        if (boot_chord) {
            if (!matrix_is_on(4, 15) && !matrix_is_on(2, 15)) {
                boot_chord = false;
            }
            return false;
        }
    }
    return process_record_user(keycode, record);
}

void matrix_scan_kb(void) {
    if (!matrix_is_on(4, 15) || !matrix_is_on(2, 15)) {
        boot_holding = false;
    } else if (!boot_holding) {
        boot_holding = true;
        boot_since   = timer_read32();
    } else if (timer_elapsed32(boot_since) >= BOOT_HOLD_MS) {
        bootloader_jump();
    }
    matrix_scan_user();
}
