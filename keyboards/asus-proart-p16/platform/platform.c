// Board bring-up for the Forte IT8252: interrupt controller, keyboard scanner
// and the interrupt dispatcher. Register provenance is in it8252.h.
#include <nds32_intrinsic.h>
#include "it8252.h"
#include "timer.h"

#define FAULT_UNHANDLED_IRQ 3u

struct it8252_fault it8252_fault;

static volatile bool kbs_irq_pending;
static uint32_t      kbs_last_pass;

static uint8_t intc_bit(uint8_t irq) {
    return (uint8_t)(1u << (irq % 8u));
}

static void intc_clear(uint8_t irq) {
    IT8252_INTC_ISR(irq / 8u) = intc_bit(irq);
}

static void intc_unmask(uint8_t irq) {
    IT8252_INTC_IER(irq / 8u) |= intc_bit(irq);
}

static void intc_mask(uint8_t irq) {
    IT8252_INTC_IER(irq / 8u) &= (uint8_t)~intc_bit(irq);
}

static void intc_enable(uint8_t irq) {
    intc_clear(irq);
    intc_unmask(irq);
}

// Everything off and every latched status cleared, so whatever ran before
// reset or before a jump into the slot cannot deliver an interrupt nobody
// handles. Stock clears the same ISRs at 0x56a2; masking the IERs is added.
static void intc_quiesce(void) {
    for (uint8_t group = 0; group < IT8252_INTC_GROUPS; group++) {
        IT8252_INTC_IER(group) = 0;
        IT8252_INTC_ISR(group) = 0xff;
    }
}

// Pins, then scanner control, then scan configuration: the state stock reaches
// through 0x5f0e, 0x5626 and 0x5fa0.
static void kbs_init(void) {
    IT8252_GPIO_GPDRD = 0xff;
    for (uint8_t n = 0; n < 8; n++) {
        IT8252_GPIO_GPCRD(n) = 0x04;
        IT8252_GPIO_GPCRE(n) = 0x00;
        IT8252_GPIO_GPCRF(n) = 0x00;
    }
    IT8252_KBS_KSOCTRL = IT8252_KBS_KSOCTRL_STOCK;
    IT8252_KBS_KSICTRL = IT8252_KBS_KSICTRL_STOCK;
    // Stock's init writes these right after the two above (0x5640-0x565a).
    // Without them Forte's scanner reports no key change at all; with them,
    // as factory recovery leaves them after a handoff, it reports every one.
    IT8252_REG8(0x00F01E21u) = 0x40;
    IT8252_REG8(0x00F01E20u) = 0x88;
    IT8252_REG8(0x00F01E40u) = 0x03;
    IT8252_REG8(0x00F01E20u) = 0x80;
    IT8252_KBS_SDC1R |= IT8252_KBS_SDC1R_SET;
    IT8252_KBS_UNK29 |= IT8252_KBS_UNK29_SET;
    IT8252_KBS_SDC2R = IT8252_KBS_SDC2R_NO_EXTRA;
    IT8252_KBS_SDC3R = IT8252_KBS_SDC3R_STOCK;
    kbs_irq_pending = false;
    intc_enable(IT8252_IRQ_KBS);
}

void it8252_board_init(void) {
    intc_quiesce();
    kbs_init();
}

// QMK calls this first thing in main().
void platform_setup(void) {
    it8252_board_init();
}

// Stock starts a pass over the result bytes when IRQ 9 fired or, from its
// 1 ms task, when the scanner reports bit 2 at 0xF01D33. A pass ends by writing
// 1 there and unmasking IRQ 9. Call it8252_kbs_pass_begin() before reading the
// result bytes and, only if it returned true, it8252_kbs_pass_end() after. At
// most one pass per tick, like stock's tick-driven poll, so writing 1 cannot
// restart the scanner more often than stock does. The pending IRQ is consumed
// here, before the read, so one arriving during the pass starts the next one.
// Doze until the next interrupt, as ITE's own firmware idles this core
// (Chromium EC's it83xx idle task): doze stops only the CPU clock, and
// standby wake_grant returns on any pending interrupt (the 1 ms tick, IRQ 9)
// even with GIE off, so turning GIE off first closes the race with one that
// arrives just before it. GIE comes back as it was.
void it8252_idle(void) {
    uint32_t gie = __nds32__mfsr(NDS32_SR_PSW) & 1u;
    __nds32__setgie_dis();
    __nds32__dsb();
    IT8252_ECPM_PLLCTRL = IT8252_ECPM_PLLCTRL_DOZE;
    (void)IT8252_ECPM_PLLCTRL;
    __asm__ __volatile__("standby wake_grant" ::: "memory");
    if (gie) {
        __nds32__setgie_en();
        __nds32__dsb();
    }
}

bool it8252_kbs_pass_begin(void) {
    if (!kbs_irq_pending && !(IT8252_KBS_UNK33 & IT8252_KBS_UNK33_READY)) {
        return false;
    }
    uint32_t now = timer_read32();
    if (now == kbs_last_pass) {
        return false;
    }
    kbs_last_pass   = now;
    kbs_irq_pending = false;
    return true;
}

void it8252_kbs_pass_end(void) {
    IT8252_KBS_UNK33 = IT8252_KBS_UNK33_RESTART;
    intc_unmask(IT8252_IRQ_KBS);
}

static void kbs_isr(void) {
    intc_mask(IT8252_IRQ_KBS);
    intc_clear(IT8252_IRQ_KBS);
    kbs_irq_pending = true;
}

// Timer at 0xF01F10-13 feeding IRQ 96, programmed as stock 0x6d16 does. Stock
// also sets up external timer 1 there; here ET1 runs the watchdog the gate
// armed, so its registers are left alone.
void it8252_tick_start(void) {
    IT8252_ECPM_CGCTRL1R &= (uint8_t)~IT8252_ECPM_CGCTRL1R_TIMER;
    IT8252_ETWD_UNK10 = 0x00;
    IT8252_ETWD_UNK13 = 0x00;
    IT8252_ETWD_UNK11 = 0x00;
    IT8252_ETWD_UNK12 = 0x20;
    intc_enable(IT8252_IRQ_TICK);

    // The INTC reaches the core on HW1, the one line stock unmasks (0x573e).
    __nds32__mtsr(__nds32__mfsr(NDS32_SR_INT_MASK) | (1u << 1), NDS32_SR_INT_MASK);
    __nds32__dsb();
    __nds32__setgie_en();
    __nds32__dsb();
}

void it8252_irq_dispatch(void) {
    uint8_t irq = (uint8_t)(IT8252_INTC_AIVCT - IT8252_AIVCT_OFFSET);

    switch (irq) {
        case IT8252_IRQ_TICK:
            intc_clear(IT8252_IRQ_TICK);
            it8252_tick_isr();
            break;
        case IT8252_IRQ_KBS:
            kbs_isr();
            break;
        default:
            // Mask it so a level source cannot hold the core in this handler.
            if (irq < IT8252_INTC_GROUPS * 8u) {
                intc_mask(irq);
            }
            it8252_fault.kind = FAULT_UNHANDLED_IRQ;
            it8252_fault.irq  = irq;
            it8252_fault.count++;
            break;
    }
}
