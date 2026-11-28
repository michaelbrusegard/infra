#include <stm32u5xx.h>

#include "platform_deps.h"
#include "timer.h"

void platform_setup(void) {
    CoreDebug->DEMCR |= CoreDebug_DEMCR_TRCENA_Msk;
    DWT->CYCCNT = 0;
    DWT->CTRL |= DWT_CTRL_CYCCNTENA_Msk;
    timer_init();
}
