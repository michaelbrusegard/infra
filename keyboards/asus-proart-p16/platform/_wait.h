// Platform half of QMK's wait.h for the IT8252: tick-based, see timer.c.
#pragma once

#include <stdint.h>

void wait_ms(uint32_t ms);
void wait_us(uint32_t us);
#define waitInputPinDelay()
