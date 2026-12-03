// USB device transport for QMK on the Forte's IT8252: EP0 control and the
// boot keyboard on interrupt IN EP1, polled from the QMK main loop.
#pragma once

#include <stdbool.h>

#include "host_driver.h"

// Resets the controller core, then connects the D+ pull-up.
void it8252_usb_init(void);

// Services bus reset, suspend, EP0 and EP1. Call it from every QMK protocol
// task pass, and while suspended.
void it8252_usb_task(void);

// True from 9 ms without a SOF on an idle bus until the next SOF or reset.
bool it8252_usb_suspended(void);

// Signals remote wakeup for 4-5 ms if the bus is suspended and the host
// enabled it, at most once per 200 ms.
void it8252_usb_wakeup_host(void);

extern host_driver_t it8252_usb_driver;
