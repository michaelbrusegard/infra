#include <stddef.h>

#include "host.h"
#include "keyboard.h"
#include "report.h"
#include "suspend.h"
#include "usb.h"

_Static_assert(offsetof(report_nkro_t, mods) == 1 && sizeof(report_nkro_t) == 1 + WOOTING_USB_REPORT_SIZE, "usb.c takes report_nkro_t without its report ID");

/* suspend_power_down_quantum() only turns the RGB matrix off with RGB_MATRIX_SLEEP. */
#if defined(RGB_MATRIX_ENABLE) && !defined(RGB_MATRIX_SLEEP)
#    error "Define RGB_MATRIX_SLEEP so the LEDs stay dark until the host configures the keyboard and while it is suspended."
#endif

static uint8_t keyboard_leds(void) {
    return wooting_usb_leds();
}

/*
 * QMK is never told about the host's boot protocol, so it keeps building
 * NKRO reports and usb.c turns them into boot reports while the host asks
 * for those. QMK would otherwise switch report kinds with keys held.
 */
static void send_nkro(report_nkro_t *report) {
    wooting_usb_send_keyboard((const uint8_t *)report + offsetof(report_nkro_t, mods));
}

/* QMK sends 6KRO reports only with NKRO turned off; they go out as the same key bits. */
static void send_keyboard(report_keyboard_t *report) {
    uint8_t state[WOOTING_USB_REPORT_SIZE] = {report->mods};
    for (int i = 0; i < KEYBOARD_REPORT_KEYS; i++) {
        uint8_t usage = report->keys[i];
        if (usage && usage / 8 < WOOTING_USB_REPORT_SIZE - 1) state[1 + usage / 8] |= (uint8_t)(1u << (usage % 8));
    }
    wooting_usb_send_keyboard(state);
}

static host_driver_t driver = {
    .keyboard_leds = keyboard_leds,
    .send_keyboard = send_keyboard,
    .send_nkro     = send_nkro,
};

/*
 * QMK starts awake, so the first task, ahead of the first keyboard_task() and
 * so before any LED frame is flushed, powers down until the host configures
 * the keyboard.
 *
 * Unlike ChibiOS, the main loop keeps scanning while asleep: a key press is
 * what makes usb.c signal remote wakeup, and usb.c sends the held keys once
 * the host resumes. That is why waking calls suspend_wakeup_init_quantum()
 * and not suspend_wakeup_init(), whose clear_keys() would release them.
 */
static bool awake = true;

void protocol_setup(void) {}

void protocol_pre_init(void) {
    wooting_usb_init();
}

void protocol_post_init(void) {
    host_set_driver(&driver);
}

void protocol_pre_task(void) {
    wooting_usb_task();

    if (wooting_usb_active() == awake) return;
    awake = !awake;
    if (awake) {
        suspend_wakeup_init_quantum();
    } else {
        suspend_power_down_quantum();
    }
}

void protocol_post_task(void) {}
