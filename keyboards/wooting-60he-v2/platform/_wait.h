#pragma once

#include <stdint.h>

/* Busy waits on the DWT cycle counter, which runs at SYSCLK from platform_setup on. */
void wait_us(uint32_t us);
void wait_ms(uint32_t ms);

#define waitInputPinDelay() wait_us(1)
