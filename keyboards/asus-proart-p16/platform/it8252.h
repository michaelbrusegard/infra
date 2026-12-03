// IT8252 registers used by the Forte bring-up. Every address and value below
// is one the stock application (FGA00000.H7606WW.001, slot A) writes or
// reads; the stock address that does it is noted. Names
// follow ChromiumOS EC chip/it83xx/registers.h where the stock offsets match
// that layout; UNK names are not in that header and their meaning is unknown.
#pragma once

#include <stdbool.h>
#include <stdint.h>

#define IT8252_REG8(addr) (*(volatile uint8_t *)(uintptr_t)(addr))

// INTC. ISRn are write-1-to-clear, IERn enables; stock uses these offsets for
// groups 1, 2 and 12 (0x56a2, 0x5ffa, 0x6d3c) and clears ISR0-ISR12 at 0x56a2.
#define IT8252_INTC_BASE 0x00F01100u
#define IT8252_INTC_ISR(g) IT8252_REG8(IT8252_INTC_BASE + ((g) < 4 ? (g) : 0x14u + 4u * ((g) - 4u)))
#define IT8252_INTC_IER(g) IT8252_REG8(IT8252_INTC_BASE + ((g) < 4 ? 4u + (g) : 0x15u + 4u * ((g) - 4u)))
#define IT8252_INTC_GROUPS 13u
// Active vector, read by the stock dispatcher at 0x250c: IRQ n reads as n + 16.
#define IT8252_INTC_AIVCT IT8252_REG8(IT8252_INTC_BASE + 0x10u)
#define IT8252_AIVCT_OFFSET 16u

// IRQ 9: keyboard scan. Handler 0x2724 masks it, clears it and wakes the scan
// task 0x5c46, which reads the result bytes and unmasks it again (0x5e90).
#define IT8252_IRQ_KBS 9u
// IRQ 96: the system tick. Handler 0x27d0 clears it and advances a counter that
// stock divides by 5, 10, 30, 50, 100, 500 and 1000 and wraps at 60000, so stock
// treats one tick as one millisecond.
#define IT8252_IRQ_TICK 96u

// GPIO. Port D carries the sense inputs and ports E and F the strobes:
// stock 0x5f0e writes GPDRD = 0xff, GPCRD0-7 = 0x04 and GPCRE0-7/GPCRF0-7 = 0.
#define IT8252_GPIO_GPDRD IT8252_REG8(0x00F01604u)
#define IT8252_GPIO_GPCRD(n) IT8252_REG8(0x00F01628u + (n))
#define IT8252_GPIO_GPCRE(n) IT8252_REG8(0x00F01630u + (n))
#define IT8252_GPIO_GPCRF(n) IT8252_REG8(0x00F01638u + (n))

// Keyboard scanner. KSOCTRL/KSICTRL come from the table at 0x10858 applied by
// 0x5626; the scan configuration from 0x5fb2 with zero extra strobes (0x5fa0).
#define IT8252_KBS_KSOCTRL IT8252_REG8(0x00F01D02u)
#define IT8252_KBS_KSICTRL IT8252_REG8(0x00F01D05u)
#define IT8252_KBS_SDC1R IT8252_REG8(0x00F01D22u)
#define IT8252_KBS_SDC2R IT8252_REG8(0x00F01D23u)
#define IT8252_KBS_SDC3R IT8252_REG8(0x00F01D24u)
#define IT8252_KBS_UNK29 IT8252_REG8(0x00F01D29u)
// Stock writes 1 here after each pass over the result bytes (0x5e96), and polls
// bit 2 to start a pass without the interrupt (0x6016).
#define IT8252_KBS_UNK33 IT8252_REG8(0x00F01D33u)
#define IT8252_KBS_KSOCTRL_STOCK 0x05u
#define IT8252_KBS_KSICTRL_STOCK 0x04u
#define IT8252_KBS_SDC1R_SET 0x20u
#define IT8252_KBS_UNK29_SET 0x80u
#define IT8252_KBS_SDC2R_NO_EXTRA 0x04u
#define IT8252_KBS_SDC3R_STOCK 0x91u
#define IT8252_KBS_UNK33_RESTART 0x01u
#define IT8252_KBS_UNK33_READY 0x04u

// Clock gating and timers, as written by stock 0x6d16 in this order.
#define IT8252_ECPM_CGCTRL1R IT8252_REG8(0x00F01E01u)
#define IT8252_ECPM_CGCTRL1R_TIMER 0x40u
// Power mode for the next standby: stock writes 0 (doze), 1 or 3 and reads it
// back before standby wake_grant (0x771c-0x77ba).
#define IT8252_ECPM_PLLCTRL IT8252_REG8(0x00F01E03u)
#define IT8252_ECPM_PLLCTRL_DOZE 0x00u
#define IT8252_ETWD_ETWCFG IT8252_REG8(0x00F01F01u)
#define IT8252_ETWD_ET1PSR IT8252_REG8(0x00F01F02u)
#define IT8252_ETWD_ET1CNTLHR IT8252_REG8(0x00F01F03u)
#define IT8252_ETWD_ET1CNTLLR IT8252_REG8(0x00F01F04u)
#define IT8252_ETWD_ETWCTRL IT8252_REG8(0x00F01F05u)
#define IT8252_ETWD_UNK10 IT8252_REG8(0x00F01F10u)
#define IT8252_ETWD_UNK11 IT8252_REG8(0x00F01F11u)
#define IT8252_ETWD_UNK12 IT8252_REG8(0x00F01F12u)
#define IT8252_ETWD_UNK13 IT8252_REG8(0x00F01F13u)

// Fault record for a debugger: written by the exception and stray-vector stubs
// in crt0.S and by the dispatcher for an IRQ it does not handle.
struct it8252_fault {
    uint32_t kind; // 1 exception, 2 unused CPU interrupt vector, 3 unhandled INTC IRQ
    uint32_t itype;
    uint32_t ipc;
    uint32_t ipsw;
    uint32_t irq;
    uint32_t count;
};
extern struct it8252_fault it8252_fault;

void it8252_board_init(void);
void it8252_tick_start(void);
void it8252_tick_isr(void);
void it8252_irq_dispatch(void);
void it8252_idle(void);
bool it8252_kbs_pass_begin(void);
void it8252_kbs_pass_end(void);
