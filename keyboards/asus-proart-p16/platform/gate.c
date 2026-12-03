// The startup gate. crt0 calls it8252_gate() after reset with interrupts off,
// before QMK. For GATE_WINDOW it reads every scan the scanner reports; one
// with Delete (sense 4, strobe 15) and Right (sense 2, strobe 15) down hands
// over to factory recovery. Otherwise it returns and QMK starts. It is the
// chord QMK itself takes, held 2 s, at run time (asus_proart_p16.c).
//
// On Forte the scanner takes one snapshot of the matrix per key change,
// reports it (IRQ 9 latched, or 0xF01D33 bit 2) and holds it until restarted;
// after a restart the bytes read all up even while keys are down. So the gate
// reads the bytes only when a pass is reported, then restarts the scanner.
// Keys held across reset are not reported until one changes, so the chord
// must be pressed, or one of its keys pressed again, inside the window.
//
// One second: a chord tapped at two a second lands in it at least once, and
// when a broken QMK hangs, the watchdog brings the gate back every five
// seconds or so, so a window is open a fifth of the time. A cold boot pays
// it once.
//
// The gate runs under recovery's 600 s watchdog, since its real duration
// rests on WNCKR pacing, and arms QMK's short one only as it returns.
//
// Time is counted in WNCKR writes, one per loop pass (about 15.26 us). The
// gate uses no timer interrupt and no vector, so a dead tick or a wrong
// vector page cannot keep it from reaching QMK or recovery.
#include <stdbool.h>
#include "gate.h"

#define UNITS_PER_MS 66u
#define MS(n) ((uint32_t)(n) * UNITS_PER_MS)
#define GATE_WINDOW MS(1000)
#define GATE_PASS_INTERVAL MS(1)

// Result bytes are active low.
#define KBS_RESULT(strobe) IT8252_REG8(0x00F01D10u + (strobe))
#define CHORD_STROBE 15u
#define CHORD_DELETE 0x10u
#define CHORD_RIGHT 0x04u

// External watchdog registers past those in it8252.h.
#define ETWD_EWDCNTLLR IT8252_REG8(0x00F01F06u)
#define ETWD_EWDCNTLHR IT8252_REG8(0x00F01F09u)

// Breadcrumbs in the duty registers of PWM channels 3-7 (0xF01805-0xF01809),
// which drive no pin (GPA3-7 stay inputs) and which factory recovery never
// writes, so a host can read them from recovery with ISP op 7; RAM does not
// survive into recovery.
//   0  0xA6 once this gate has run (the trial gate wrote 0xA5)
//   1  stage << 4 | reason. Stage 1: in the window, 2: QMK started. Reason,
//      set on the way into recovery: 1 the chord in the window, 2 QMK's
//      bootloader_jump, 3 a fault (crt0's stub), 0 none yet.
//   2  passes reported in the window
//   3  of those, snapshots with Delete down
//   4  of those, snapshots with Right down
// Counts saturate at 255.
#define CRUMB_GATE 0xA6u
#define STAGE_WINDOW 0x10u
#define STAGE_QMK 0x20u

struct counts {
    uint8_t reports, deletes, rights;
};

// A pass is complete when IRQ 9 latched or the scanner set bit 2 at 0xF01D33,
// the two signals stock reads (platform.c).
static bool scan_ready(void) {
    return (IT8252_INTC_ISR(IT8252_IRQ_KBS / 8u) & (1u << (IT8252_IRQ_KBS % 8u))) || (IT8252_KBS_UNK33 & IT8252_KBS_UNK33_READY);
}

static void scan_restart(void) {
    IT8252_INTC_ISR(IT8252_IRQ_KBS / 8u) = (uint8_t)(1u << (IT8252_IRQ_KBS % 8u));
    IT8252_KBS_UNK33 = IT8252_KBS_UNK33_RESTART;
}

static uint8_t count(uint8_t n, bool more) {
    return (uint8_t)(n + (more && n < 255u));
}

// One poll at time now: true if the reported snapshot holds the chord. now is
// unused; it is kept in $r0 for the simulator tests, which play the scanner
// from it.
static bool __attribute__((noinline, noclone)) gate_poll(uint32_t now, struct counts *c) {
    (void)now;
    if (!scan_ready()) {
        return false;
    }
    uint8_t down = (uint8_t)~KBS_RESULT(CHORD_STROBE);
    scan_restart();
    c->reports = count(c->reports, true);
    c->deletes = count(c->deletes, down & CHORD_DELETE);
    c->rights  = count(c->rights, down & CHORD_RIGHT);
    IT8252_CRUMB(2) = c->reports;
    IT8252_CRUMB(3) = c->deletes;
    IT8252_CRUMB(4) = c->rights;
    return (down & (CHORD_DELETE | CHORD_RIGHT)) == (CHORD_DELETE | CHORD_RIGHT);
}

static void intc_off(void) {
    for (uint8_t group = 0; group < IT8252_INTC_GROUPS; group++) {
        IT8252_INTC_IER(group) = 0;
        IT8252_INTC_ISR(group) = 0xff;
    }
}

// Factory recovery's watchdog setup (0x1e13c, stock's twin at 0x8b5c) with a
// count in 32 Hz ticks: ET1 prescaler 2 and reload 0xffff, the watchdog on
// ET1's prescaler with key match (ETWCFG 0x30), stop-count off. Recovery asks
// for 600000 ms, which 0x8b5c turns into 600000 / 3125 * 100 = 0x4b00. The
// key then restarts the count from the new value, whether or not writing the
// count alone does on a running watchdog.
void it8252_watchdog_arm(uint16_t ticks) {
    IT8252_ETWD_ET1PSR = 0x02;
    IT8252_ETWD_ET1CNTLHR = 0xff;
    IT8252_ETWD_ET1CNTLLR = 0xff;
    IT8252_ETWD_ETWCFG |= 0x30;
    IT8252_ETWD_ETWCTRL |= 0x10;
    IT8252_ETWD_ETWCTRL &= (uint8_t)~0x20;
    ETWD_EWDCNTLHR = (uint8_t)(ticks >> 8);
    ETWD_EWDCNTLLR = (uint8_t)ticks;
    it8252_watchdog_feed();
}

void it8252_gate(void) {
    it8252_watchdog_arm(IT8252_WATCHDOG_RECOVERY);
    IT8252_CRUMB(0) = CRUMB_GATE;
    IT8252_CRUMB(1) = STAGE_WINDOW;
    for (uint8_t n = 2; n < 5; n++) {
        IT8252_CRUMB(n) = 0;
    }
    it8252_board_init();
    scan_restart();

    struct counts c    = {0, 0, 0};
    uint32_t      next = 0;
    for (uint32_t now = 0; now != GATE_WINDOW; now++) {
        IT8252_GCTRL_WNCKR = 0;
        if (now != next) {
            continue;
        }
        next = now + GATE_PASS_INTERVAL;
        if (gate_poll(now, &c)) {
            it8252_handoff_reason(IT8252_HANDOFF_CHORD);
            it8252_recovery_handoff();
        }
    }
    intc_off();
    IT8252_CRUMB(1) = STAGE_QMK;
    it8252_watchdog_arm(IT8252_WATCHDOG_QMK);
}
