#pragma once

#include <stdbool.h>
#include <stdint.h>

#include <stm32u5xx.h>

/*
 * Analog scan selection for the Wooting 60HE v2, as read from the stock 2.14.2
 * application. The caller has already configured the GPIO outputs and ADC1:
 * mux address s0..s3 on PA0, PA1, PA4, PA5; active-low bank lines on PA15,
 * PC10, PC11, PC12; banks read on ADC1 channels 1..4.
 *
 * The scanner works the way stock's Tachyon mode does: every bank line low at
 * once, so one mux address puts a sensor of each bank on its own channel.
 */

#define SCAN_SELECT_BANKS 4
#define SCAN_SELECT_ADDRESSES 16

/* Drives all four mux address lines in one BSRR write. */
bool scan_select_address(uint8_t address);

/* Pulls all four bank lines low. */
void scan_select_banks(void);

/*
 * Adds every bank's channel to PCSEL and sets ADC1's regular sequence to
 * them in bank order, so one trigger reads one sensor of each bank, as
 * stock's SQR1 0x040c2043 does. Stock does both before the linearity
 * calibration and ADEN. Call it with no conversion running, since PCSEL and
 * SQR1 only take writes while ADSTART and JADSTART are clear.
 */
void scan_select_sequence(void);

/* ADC1's data register; the tests replace it, since on the chip a read also clears EOC. */
#ifndef SCAN_SELECT_DR
#    define SCAN_SELECT_DR (ADC1->DR)
#endif
