// The stock application's handoff to Forte's factory USB recovery
// (FGA00000.H7606WW.001, 0xe384-0xe3ae), step for step:
//   0x5700(0)   GIE off, INT_MASK = 0
//   0xf0e6      status stage for the control request that asked for recovery:
//               left out, there is no such request here
//   0x6d94(5)   5 ms
//   0xf02f50    USB device control = 0x08: off the bus
//   0x6d94(1000) 1 s for the host to notice
//   0xf020ff    0x99: recovery (0x1ed00) reads this as "an application handed
//               over", and then skips the clock writes at 0x1ed20-0x1ed54
//   j 0x1e000   recovery entry
// Because of that skip, the clock writes stock's init makes (0x5640-0x565a,
// the same four values recovery would write) come first. Every interrupt
// source is also masked, a superset of what stock's 0x6d94 masks.
// Behind the gate the watchdog may be QMK's 4 s one, so it is set to
// recovery's 600 s first; recovery sets its own once it starts.
#include <nds32_intrinsic.h>
#include "gate.h"

#define ECPM_UNK20 IT8252_REG8(0x00F01E20u)
#define ECPM_UNK21 IT8252_REG8(0x00F01E21u)
#define ECPM_UNK40 IT8252_REG8(0x00F01E40u)
#define USB_DC_CONTROL IT8252_REG8(0x00F02F50u)
#define USB_DC_OFF_BUS 0x08u
#define GCTRL_HANDOFF IT8252_REG8(0x00F020FFu)
#define HANDOFF_FROM_APPLICATION 0x99u

// it8252_factory_recovery is the recovery block's entry, 0x1e000, given to
// the linker with --defsym: defined in this file, the assembler would encode
// the address as the jump's PC-relative displacement.

// Stock 0x6df0: 70 WNCKR writes per millisecond.
static void __attribute__((noinline)) stock_delay_ms(uint32_t ms) {
    for (; ms; ms--) {
        for (uint8_t n = 70; n; n--) {
            IT8252_GCTRL_WNCKR = 0;
        }
    }
}

void it8252_recovery_handoff(void) {
    it8252_watchdog_arm(IT8252_WATCHDOG_RECOVERY);
    if (!(IT8252_CRUMB(1) & 0x0Fu)) {
        it8252_handoff_reason(IT8252_HANDOFF_FAULT);
    }
    __nds32__setgie_dis();
    __nds32__dsb();
    __nds32__mtsr(0, NDS32_SR_INT_MASK);
    __nds32__dsb();
    for (uint8_t group = 0; group < IT8252_INTC_GROUPS; group++) {
        IT8252_INTC_IER(group) = 0;
        IT8252_INTC_ISR(group) = 0xff;
    }

    ECPM_UNK21 = 0x40;
    ECPM_UNK20 = 0x88;
    ECPM_UNK40 = 0x03;
    ECPM_UNK20 = 0x80;

    stock_delay_ms(5);
    USB_DC_CONTROL = USB_DC_OFF_BUS;
    stock_delay_ms(1000);
    GCTRL_HANDOFF = HANDOFF_FROM_APPLICATION;
    __asm__ __volatile__("j it8252_factory_recovery" ::: "memory");
    __builtin_unreachable();
}
