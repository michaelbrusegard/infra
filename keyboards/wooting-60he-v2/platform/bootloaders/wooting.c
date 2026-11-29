#include <stm32u5xx.h>

#include "bootloader.h"

/*
 * The stock 2.14.2 application enters Wooting's bootloader this way (0x80211f0):
 * it writes 0x504 to TAMP backup register 0 and the reset flags Wootility
 * sends (bit 0 high speed, bit 1 force normal mode, bit 2 RGB off) to backup
 * register 1, then resets.
 */
#define WOOTING_BOOTLOADER_MAGIC 0x504U

void bootloader_jump(void) {
    RCC->AHB3ENR |= RCC_AHB3ENR_PWREN;
    RCC->APB3ENR |= RCC_APB3ENR_RTCAPBEN;
    (void)RCC->APB3ENR;
    PWR->DBPR |= PWR_DBPR_DBP;
    TAMP->BKP0R = WOOTING_BOOTLOADER_MAGIC;
    TAMP->BKP1R = 0;
    PWR->DBPR &= ~PWR_DBPR_DBP;
    NVIC_SystemReset();
}

void mcu_reset(void) {
    NVIC_SystemReset();
}
