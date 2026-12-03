// SPDX-License-Identifier: GPL-2.0-or-later
//
// QMK protocol for the IT8252 USB transport (it8252_usb.c). The
// transport is polled from both ends of every main-loop pass; nothing here
// uses interrupts.
#include "host.h"
#include "it8252_usb.h"
#include "suspend.h"

void protocol_setup(void) {}

void protocol_pre_init(void) {}

void protocol_post_init(void) {
    it8252_usb_init();
    host_set_driver(&it8252_usb_driver);
}

// QMK's ChibiOS protocol_pre_task: while the bus is suspended the keyboard
// task does not run; a pressed key wakes the host if it enabled remote wakeup.
// The transport is polled in the loop, since nothing else sees the resume.
// suspend_wakeup_init() runs when the suspend ends, by resume or bus reset.
void protocol_pre_task(void) {
    it8252_usb_task();
    if (!it8252_usb_suspended()) return;
    while (it8252_usb_suspended()) {
        suspend_power_down();
        if (suspend_wakeup_condition()) it8252_usb_wakeup_host();
        it8252_usb_task();
    }
    suspend_wakeup_init();
}

void protocol_post_task(void) {
    it8252_usb_task();
}
