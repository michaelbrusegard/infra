// QMK timer and wait API on the IRQ 96 tick. Rounding wait_us() up to whole
// ticks would turn the USB transport's 200 x wait_us(15) STALL wait into
// 200-400 ms, so it is a busy loop calibrated against the tick when the timer
// starts. timer_init() starts
// the tick and enables interrupts; nothing here works before it.
#include <timer.h>
#include "it8252.h"
#include "wait.h"

volatile uint32_t timer_count;
static uint32_t   saved_count;
// Passes of spin() per tick, 0 until calibrated. A tick is about 1 ms.
uint32_t it8252_spins_per_tick;

void it8252_tick_isr(void) {
    timer_count++;
}

// Loops until timer_count equals stop, or limit times. Calibration and delays
// run this same loop, so one pass costs the same in both.
static uint32_t __attribute__((noinline)) spin(uint32_t stop, uint32_t limit) {
    uint32_t n = 0;
    while (n < limit && timer_count != stop) {
        n++;
    }
    return n;
}

// From one tick edge, three whole ticks; the largest count wins, because an
// interrupt during a tick can only lower it.
static void calibrate(void) {
    uint32_t edge = timer_count + 1;
    uint32_t best = 0;
    spin(edge, UINT32_MAX);
    for (uint8_t i = 0; i < 3; i++) {
        uint32_t n = spin(++edge, UINT32_MAX);
        if (n > best) {
            best = n;
        }
    }
    it8252_spins_per_tick = best;
}

void timer_init(void) {
    timer_count = 0;
    it8252_tick_start();
    calibrate();
}

void timer_clear(void) {
    timer_count = 0;
}

void timer_save(void) {
    saved_count = timer_count;
}

void timer_restore(void) {
    timer_count = saved_count;
}

uint16_t timer_read(void) {
    return (uint16_t)timer_count;
}

uint32_t timer_read32(void) {
    return timer_count;
}

// Waits for ms + 1 tick edges, so at least ms whole ticks pass however far into
// the current tick the call starts.
void wait_ms(uint32_t ms) {
    uint32_t start = timer_read32();
    while (TIMER_DIFF_32(timer_read32(), start) <= ms) {
    }
}

// Rounds up to whole loop passes. Interrupts during the wait only lengthen it.
void wait_us(uint32_t us) {
    uint32_t per_tick = it8252_spins_per_tick;
    if (!per_tick) {
        wait_ms((us + 999u) / 1000u);
        return;
    }
    // timer_count cannot reach this value for weeks.
    uint32_t never = timer_count + 0x80000000u;
    for (; us >= 1000u; us -= 1000u) {
        spin(never, per_tick);
    }
    spin(never, (us * per_tick + 999u) / 1000u);
}
