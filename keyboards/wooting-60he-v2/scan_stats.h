#pragma once

#include <stdint.h>

/*
 * The scanner's own account of its timing since boot, for the gaming
 * interface's feature report. Reading it changes nothing. All fields are
 * little-endian; counters wrap, so a reader compares two reports.
 *
 *  0  u8   version, 2
 *  1  u8   scanner state: 0 off, 1 scanning, 2 waiting for QMK, 3 faulted
 *  2  u16  ADC faults recovered from
 *  4  u32  TIM2 microseconds at the reply
 *  8  u32  full scans
 * 12  u32  scans that started after their 125 us slot, other than after a wait
 * 16  u32  waits for QMK, each when it had 16 matrix changes still to take
 * 20  u32  microseconds spent in the scan interrupt
 * 24  u32  matrix_scan calls, one per pass of QMK's main loop
 * 28  u16  longest time from one scan's start to the next, in us
 * 30  u16  longest time between two matrix_scan calls, in us
 *
 * The first fault since power-on, kept until the next reset, with the
 * registers that tell its cause as they read when it was caught, so a host
 * that reads within the 6 s before a scanner that never worked hands over to
 * the bootloader learns why:
 *
 * 32  u8   stage, 0 if none: 1 ADC would not stop, 2 PLL2 did not lock,
 *          3 regulator not ready, 4 linearity calibration did not end,
 *          5 ADC not ready, 6 a boot sequence did not end, 7 a boot sequence
 *          overran, 8 TIM1 never reached its compare, 9 TIM1 compared but no
 *          sequence ended, 10 a reading waited with no interrupt, 11 a scan
 *          sequence overran, 12 a scan sequence stopped between ranks
 * 33  u8   ADC start it happened on, 1 for the one at boot
 * 34  u8   stage of the latest fault
 * 35  u8   ADC starts so far, saturating at 255
 * 36  u32  TIM2 microseconds when it was caught
 * 40  u32  ADC1 ISR
 * 44  u32  ADC1 CR
 * 48  u16  TIM1 SR
 * 50  u16  TIM1 CR1
 * 52  u16  TIM1 CNT
 * 54  u16  TIM1 CCR1
 * 56  u32  scan sequences that ended in that start before it
 *
 * The longest times saturate at 65535 and leave out the first scan after the
 * ADC starts and the first matrix_scan call.
 */

#define WOOTING_SCAN_STATS_SIZE 60

/* Call from the main loop. */
void wooting_scan_stats(uint8_t report[WOOTING_SCAN_STATS_SIZE]);
