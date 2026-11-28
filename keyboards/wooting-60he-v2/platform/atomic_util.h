#pragma once

#include <stdint.h>

#include <stm32u5xx.h>

static __inline__ uint32_t __interrupt_disable__(void) {
    __disable_irq();
    return 1;
}

static __inline__ void __interrupt_enable__(const uint32_t *__s) {
    (void)__s;
    __enable_irq();
    __asm__ volatile("" ::: "memory");
}

static __inline__ uint32_t __interrupt_lock__(void) {
    uint32_t primask = __get_PRIMASK();
    __disable_irq();
    return primask;
}

static __inline__ void __interrupt_unlock__(const uint32_t *__s) {
    __set_PRIMASK(*__s);
    __asm__ volatile("" ::: "memory");
}

#define ATOMIC_BLOCK(type) for (type, __ToDo = 1; __ToDo; __ToDo = 0)
#define ATOMIC_FORCEON uint32_t status_save __attribute__((__cleanup__(__interrupt_enable__))) = __interrupt_disable__()
#define ATOMIC_RESTORESTATE uint32_t status_save __attribute__((__cleanup__(__interrupt_unlock__))) = __interrupt_lock__()

#define ATOMIC_BLOCK_RESTORESTATE ATOMIC_BLOCK(ATOMIC_RESTORESTATE)
#define ATOMIC_BLOCK_FORCEON ATOMIC_BLOCK(ATOMIC_FORCEON)
