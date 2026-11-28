#include <stm32u5xx.h>

#include "wait.h"

void wait_us(uint32_t us) {
    uint32_t start  = DWT->CYCCNT;
    uint32_t cycles = us * (SystemCoreClock / 1000000U);
    while (DWT->CYCCNT - start < cycles) {
    }
}

void wait_ms(uint32_t ms) {
    while (ms--) {
        wait_us(1000);
    }
}
