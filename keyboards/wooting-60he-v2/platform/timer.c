#include <stm32u5xx.h>

#include "timer.h"

/*
 * A 1 kHz SysTick counts milliseconds from platform_setup on, before USB and
 * the matrix start. The count only ever runs forward: TinyUSB measures its
 * timeouts with timer_read32, so timer_init keeps the count going instead of
 * restarting it, and timer_clear moves an offset.
 */
static volatile uint32_t ticks;
static uint32_t          offset;
static uint32_t          saved;

void SysTick_Handler(void) {
    ticks++;
}

/* SysTick_Config sets SysTick to the lowest priority, so the priority goes on after it. */
void timer_init(void) {
    if (!(SysTick->CTRL & SysTick_CTRL_ENABLE_Msk)) {
        SysTick_Config(SystemCoreClock / 1000U);
    }
    NVIC_SetPriority(SysTick_IRQn, 0);
}

void timer_clear(void) {
    offset = ticks;
}

void timer_save(void) {
    saved = timer_read32();
}

void timer_restore(void) {
    offset = ticks - saved;
}

uint16_t timer_read(void) {
    return (uint16_t)timer_read32();
}

uint32_t timer_read32(void) {
    return ticks - offset;
}
