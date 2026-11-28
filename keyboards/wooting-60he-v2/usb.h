#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * USB keyboard for the Wooting 60HE v2: an N-key rollover keyboard that also
 * speaks the boot protocol, and the gaming interface, on the STM32U595 OTG_HS
 * core (nonsecure, 0x42040000) and its embedded HS PHY, through TinyUSB 0.21.0
 * (rev dae3f9a366bfcddbf9dcf1b48d7500286a849539).
 *
 * The board's clock setup has to run first and leave PLL1 as the stock 2.14.2
 * firmware does: HSE 25 MHz, M=5, N=32, P=5, R=1, so SYSCLK is 160 MHz and
 * PLL1P is the 32 MHz PHY reference, with VOS range 1 and SystemCoreClock set.
 * wooting_usb_init() then turns on PLL1P and everything else USB needs.
 *
 * Call everything here from the main loop, not from an interrupt.
 */

void wooting_usb_init(void);
void wooting_usb_task(void);

/* QMK's report_nkro_t after its report ID. */
#define WOOTING_USB_REPORT_SIZE 31

/*
 * Queues the key state: modifier bits, then one bit per key usage from 0x00
 * to 0xEF. The host gets it as is in report protocol, and as an 8-byte boot
 * report in boot protocol, as a BIOS asks for, with the rollover error past
 * six keys. The queue preserves up to 16 pending changes. On overflow the
 * next report carries the current state, so short taps can be lost.
 */
void wooting_usb_send_keyboard(const uint8_t state[WOOTING_USB_REPORT_SIZE]);

/* The host's keyboard LED bits: num lock 0x01, caps 0x02, scroll 0x04. */
uint8_t wooting_usb_leds(void);

/*
 * Whether the host has gaming mode on, through the second interface's output
 * report. It is off at power-on and whenever the host configures or
 * unconfigures the keyboard, so a replug or a newly booted host starts off.
 */
bool wooting_usb_gaming(void);

/*
 * Whether the host has configured the keyboard and not suspended it. It is
 * false from power-on until enumeration, and after a bus reset until the host
 * configures the keyboard again, which TinyUSB does not report as an unmount.
 */
bool wooting_usb_active(void);

void OTG_HS_IRQHandler(void);
