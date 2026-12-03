// Startup gate for the Forte IT8252: after reset the keyboard runs QMK unless
// Delete and Right are seen down together in the first second, which hands
// over to the factory USB recovery instead.
#pragma once

#include <stdint.h>
#include "it8252.h"

// GCTRL WNCKR: each write waits for the next rising edge of the 65.536 kHz
// clock. Stock's delay (0x6df0) writes it 70 times per millisecond, factory
// recovery's (0x1e9e2) 66 times.
#define IT8252_GCTRL_WNCKR IT8252_REG8(0x00F0200Bu)

// External watchdog. Stock 0x8c06 and Zephyr's it8xxx2 driver restart it by
// writing 0x5C to EWDKEYR; with key match on (ETWCFG bit 5) any other value
// resets the chip at once, which is how factory recovery's C4 restarts it.
#define IT8252_ETWD_EWDKEYR IT8252_REG8(0x00F01F07u)
#define IT8252_WATCHDOG_KEY 0x5Cu
// Counts in 32 Hz ticks (ET1 prescaler 2). Recovery's own 600,000 ms is
// 0x4b00. QMK's must outlast any wait in its main and suspend loops (a few
// ms) and, should a re-arm not take, the handoff's 1.005 s plus recovery's
// start-up until it arms its own.
#define IT8252_WATCHDOG_HZ 32u
#define IT8252_WATCHDOG_RECOVERY (600u * IT8252_WATCHDOG_HZ)
#define IT8252_WATCHDOG_QMK (4u * IT8252_WATCHDOG_HZ)

// Breadcrumbs, laid out in gate.c. Byte 1's low nibble says why recovery was
// entered; the handoff records a fault when nobody set one.
#define IT8252_CRUMB(n) IT8252_REG8(0x00F01805u + (n))
#define IT8252_HANDOFF_CHORD 1u
#define IT8252_HANDOFF_BOOTLOADER 2u
#define IT8252_HANDOFF_FAULT 3u

static inline void it8252_watchdog_feed(void) {
    IT8252_ETWD_EWDKEYR = IT8252_WATCHDOG_KEY;
}

static inline void it8252_handoff_reason(uint8_t reason) {
    IT8252_CRUMB(1) = (uint8_t)((IT8252_CRUMB(1) & 0xF0u) | reason);
}

// Returns, with the QMK watchdog armed, unless the chord was pressed; then it
// hands over to recovery. Runs with interrupts off throughout.
void it8252_gate(void);
void it8252_watchdog_arm(uint16_t ticks);
void it8252_recovery_handoff(void) __attribute__((noreturn));
