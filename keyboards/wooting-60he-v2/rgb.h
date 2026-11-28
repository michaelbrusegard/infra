#pragma once

#include <stdint.h>

#include "stock_rgb.h"

/* The brightness every LED is set at from its next colour on, as lighting_pwm() takes it. Starts at 255. */
void wooting_rgb_level(uint8_t level);
