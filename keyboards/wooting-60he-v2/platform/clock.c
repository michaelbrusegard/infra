#include <stdbool.h>

#include <stm32u5xx.h>

#include "bootloader.h"

/*
 * The clock tree of the stock 2.14.2 application: the 25 MHz crystal on HSE
 * through PLL1 (M=5, N=32) gives a 160 MHz VCO. PLL1R drives SYSCLK, HCLK and
 * every APB bus at 160 MHz. PLL1P (VCO/5) is 32 MHz, the reference the USB
 * code feeds to the OTG_HS PHY, which takes only HSE or PLL1P. Running above
 * 55 MHz needs voltage range 1 with the EPOD booster, whose input is the PLL1
 * input divided by MBOOST: 25 MHz / 2 = 12.5 MHz.
 */
#define HSE_HZ 25000000U
#define PLL1_M 5U
#define PLL1_N 32U
#define PLL1_P 5U
#define PLL1_Q 2U
#define PLL1_R 1U
#define PLL1_MBOOST_DIV2 1U

#define SYSCLK_HZ (HSE_HZ / PLL1_M * PLL1_N / PLL1_R)

_Static_assert(SYSCLK_HZ == 160000000U, "SYSCLK is the U595's 160 MHz maximum");
_Static_assert(HSE_HZ / PLL1_M * PLL1_N / PLL1_P == 32000000U, "PLL1P is a reference clock the OTG_HS PHY accepts");
_Static_assert(HSE_HZ / PLL1_M >= 4000000U && HSE_HZ / PLL1_M <= 8000000U, "PLL1RGE 0 covers a 4 to 8 MHz PLL1 input");

/*
 * There is no timer yet, so every wait counts its polls. A poll is a
 * peripheral read and a few instructions, at least six cycles, so CLOCK_POLLS
 * lasts over 120 ms at MSIS's 48 MHz maximum, where HSE starts, against ST's
 * 100 ms HSE startup timeout, and a few seconds at most at the 4 MHz reset
 * clock.
 */
#define CLOCK_POLLS 1000000U

uint32_t SystemCoreClock = 4000000U;

static bool wait_for(volatile uint32_t *reg, uint32_t mask, uint32_t want) {
    for (uint32_t polls = CLOCK_POLLS; polls > 0; polls--) {
        if ((*reg & mask) == want) {
            return true;
        }
    }
    return false;
}

/* The bootloader may have left SYSCLK on PLL1, which cannot be changed while it runs. */
static bool leave_pll1(void) {
    RCC->CR |= RCC_CR_MSISON;
    if (!wait_for(&RCC->CR, RCC_CR_MSISRDY, RCC_CR_MSISRDY)) {
        return false;
    }
    RCC->CFGR1 &= ~RCC_CFGR1_SW;
    if (!wait_for(&RCC->CFGR1, RCC_CFGR1_SWS, 0)) {
        return false;
    }
    RCC->CR &= ~RCC_CR_PLL1ON;
    return wait_for(&RCC->CR, RCC_CR_PLL1RDY, 0);
}

static bool clock_init(void) {
    if (!leave_pll1()) {
        return false;
    }

    RCC->CR |= RCC_CR_HSEON;
    if (!wait_for(&RCC->CR, RCC_CR_HSERDY, RCC_CR_HSERDY)) {
        return false;
    }

    /* PLL1MBOOST only takes writes while the booster is off. */
    PWR->VOSR &= ~PWR_VOSR_BOOSTEN;
    RCC->PLL1CFGR = (3U << RCC_PLL1CFGR_PLL1SRC_Pos) | ((PLL1_M - 1U) << RCC_PLL1CFGR_PLL1M_Pos) | (PLL1_MBOOST_DIV2 << RCC_PLL1CFGR_PLL1MBOOST_Pos) | RCC_PLL1CFGR_PLL1REN;
    RCC->PLL1DIVR = ((PLL1_N - 1U) << RCC_PLL1DIVR_PLL1N_Pos) | ((PLL1_P - 1U) << RCC_PLL1DIVR_PLL1P_Pos) | ((PLL1_Q - 1U) << RCC_PLL1DIVR_PLL1Q_Pos) | ((PLL1_R - 1U) << RCC_PLL1DIVR_PLL1R_Pos);
    RCC->PLL1FRACR = 0;

    PWR->VOSR = PWR_VOSR_VOS_0 | PWR_VOSR_VOS_1 | PWR_VOSR_BOOSTEN;
    if (!wait_for(&PWR->VOSR, PWR_VOSR_VOSRDY | PWR_VOSR_BOOSTRDY, PWR_VOSR_VOSRDY | PWR_VOSR_BOOSTRDY)) {
        return false;
    }

    FLASH->ACR = (FLASH->ACR & ~FLASH_ACR_LATENCY) | FLASH_ACR_LATENCY_4WS | FLASH_ACR_PRFTEN;
    if (!wait_for(&FLASH->ACR, FLASH_ACR_LATENCY, FLASH_ACR_LATENCY_4WS)) {
        return false;
    }

    RCC->CR |= RCC_CR_PLL1ON;
    if (!wait_for(&RCC->CR, RCC_CR_PLL1RDY, RCC_CR_PLL1RDY)) {
        return false;
    }

    /* Step HCLK through /2 across the switch, as ST's HAL does above 80 MHz. */
    RCC->CFGR2 = (RCC->CFGR2 & ~RCC_CFGR2_HPRE) | RCC_CFGR2_HPRE_3;
    RCC->CFGR1 = (RCC->CFGR1 & ~RCC_CFGR1_SW) | RCC_CFGR1_SW_0 | RCC_CFGR1_SW_1;
    if (!wait_for(&RCC->CFGR1, RCC_CFGR1_SWS, RCC_CFGR1_SWS_0 | RCC_CFGR1_SWS_1)) {
        return false;
    }
    for (volatile uint32_t i = 0; i < 100; i++) {
    }
    RCC->CFGR2 &= ~(RCC_CFGR2_HPRE | RCC_CFGR2_PPRE1 | RCC_CFGR2_PPRE2);
    RCC->CFGR3 &= ~RCC_CFGR3_PPRE3;
    return true;
}

/*
 * The instruction cache, which stock turns on at boot too. Flash at 160 MHz
 * takes 4 wait states, so code runs at about half speed without it. It
 * invalidates itself after reset; if that never ends, code runs uncached.
 */
static void icache_init(void) {
    if (wait_for(&ICACHE->SR, ICACHE_SR_BUSYF, 0)) {
        ICACHE->CR |= ICACHE_CR_EN;
    }
}

/*
 * Runs from startup_reset with interrupts off, before SysTick. If a clock
 * does not come up, SYSCLK stays on the clock it already ran from, and USB
 * cannot run, so this asks Wooting's bootloader to stay up for an update
 * instead. bootloader_jump touches only the RCC, PWR and TAMP registers,
 * which work on any SYSCLK, and then resets the chip.
 */
void SystemInit(void) {
    RCC->AHB3ENR |= RCC_AHB3ENR_PWREN;
    (void)RCC->AHB3ENR;

    if (!clock_init()) {
        bootloader_jump();
        for (;;) {
        }
    }
    SystemCoreClock = SYSCLK_HZ;
    icache_init();
}
