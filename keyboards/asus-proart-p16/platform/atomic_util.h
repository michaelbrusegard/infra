// QMK's ATOMIC_BLOCK on the IT8252: PSW.GIE (bit 0) cleared for the block,
// then restored or forced on. The compiler barriers keep memory accesses inside.
#pragma once

#include <stdint.h>
#include <nds32_intrinsic.h>

static __inline__ uint32_t __it8252_irq_save(void) {
    uint32_t psw = __nds32__mfsr(NDS32_SR_PSW);
    __nds32__setgie_dis();
    __nds32__dsb();
    __asm__ __volatile__("" ::: "memory");
    return psw;
}

static __inline__ void __it8252_irq_restore(const uint32_t *psw) {
    __asm__ __volatile__("" ::: "memory");
    if (*psw & 1u) {
        __nds32__setgie_en();
    }
}

static __inline__ void __it8252_irq_on(const uint32_t *psw) {
    (void)psw;
    __asm__ __volatile__("" ::: "memory");
    __nds32__setgie_en();
}

#define ATOMIC_RESTORESTATE uint32_t __it8252_psw __attribute__((__cleanup__(__it8252_irq_restore))) = __it8252_irq_save()
#define ATOMIC_FORCEON uint32_t __it8252_psw __attribute__((__cleanup__(__it8252_irq_on))) = __it8252_irq_save()
#define ATOMIC_BLOCK(type) for (type, __ToDo = 1; __ToDo; __ToDo = 0)
#define ATOMIC_BLOCK_RESTORESTATE ATOMIC_BLOCK(ATOMIC_RESTORESTATE)
#define ATOMIC_BLOCK_FORCEON ATOMIC_BLOCK(ATOMIC_FORCEON)
