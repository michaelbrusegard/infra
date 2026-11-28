#include <setjmp.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include <stm32u5xx.h>

#include "bootloader.h"

void SystemInit(void);
extern uint32_t SystemCoreClock;

/* Each fault keeps one status poll in SystemInit from ever succeeding. */
enum fault {
    NONE,
    NO_MSIS,
    SYSCLK_STAYS_ON_PLL1,
    PLL1_STAYS_LOCKED,
    NO_HSE,
    NO_VOS,
    NO_BOOST,
    NO_LATENCY,
    NO_PLL1_LOCK,
    NO_SWITCH,
    ICACHE_BUSY,
    FAULTS,
};

static const char *const names[FAULTS] = {
    "none", "MSIS never ready", "SYSCLK stays on PLL1", "PLL1 stays locked", "HSE never ready", "VOS never ready", "booster never ready", "flash latency never set", "PLL1 never locks", "SYSCLK never switches to PLL1",
    "instruction cache never done invalidating",
};

#define SW_PLL1 (RCC_CFGR1_SW_0 | RCC_CFGR1_SW_1)
#define VOS_RANGE_1 (PWR_VOSR_VOS_0 | PWR_VOSR_VOS_1)

static RCC_TypeDef   rcc;
static PWR_TypeDef   pwr;
static FLASH_TypeDef flash;
static ICACHE_TypeDef icache;
static enum fault    fault;
static int           bootloader_requests;
static int           bad_switches;
static jmp_buf       stopped;

static int failures;

#define CHECK(cond, ...)                                \
    do {                                                \
        if (!(cond)) {                                  \
            failures++;                                 \
            printf("FAIL %s:%d: ", __FILE__, __LINE__); \
            printf(__VA_ARGS__);                        \
            printf("\n");                               \
        }                                               \
    } while (0)

void bootloader_jump(void) {
    bootloader_requests++;
    longjmp(stopped, 1);
}

static bool switch_ok(uint32_t sw) {
    if (sw == 0) {
        return (rcc.CR & RCC_CR_MSISRDY) && fault != SYSCLK_STAYS_ON_PLL1;
    }
    if (sw != SW_PLL1 || !(rcc.CR & RCC_CR_PLL1RDY) || fault == NO_SWITCH) {
        return false;
    }
    /* 160 MHz needs range 1 with the booster, 4 flash wait states, and HCLK stepped through /2. */
    if ((pwr.VOSR & (PWR_VOSR_VOS | PWR_VOSR_BOOSTRDY)) != (VOS_RANGE_1 | PWR_VOSR_BOOSTRDY) || (flash.ACR & FLASH_ACR_LATENCY) != FLASH_ACR_LATENCY_4WS || (rcc.CFGR2 & RCC_CFGR2_HPRE) != RCC_CFGR2_HPRE_3) {
        bad_switches++;
    }
    return true;
}

RCC_TypeDef *fake_rcc(void) {
    uint32_t sws = (rcc.CFGR1 & RCC_CFGR1_SWS) >> RCC_CFGR1_SWS_Pos;
    if ((rcc.CR & RCC_CR_MSISON) && fault != NO_MSIS) {
        rcc.CR |= RCC_CR_MSISRDY;
    } else {
        rcc.CR &= ~RCC_CR_MSISRDY;
    }
    if ((rcc.CR & RCC_CR_HSEON) && fault != NO_HSE) {
        rcc.CR |= RCC_CR_HSERDY;
    } else {
        rcc.CR &= ~RCC_CR_HSERDY;
    }
    /* PLL1 keeps running while it drives SYSCLK. */
    if (!(rcc.CR & RCC_CR_PLL1ON) && sws != SW_PLL1 && fault != PLL1_STAYS_LOCKED) {
        rcc.CR &= ~RCC_CR_PLL1RDY;
    }
    if ((rcc.CR & RCC_CR_PLL1ON) && (rcc.CR & RCC_CR_HSERDY) && fault != NO_PLL1_LOCK) {
        rcc.CR |= RCC_CR_PLL1RDY;
    }
    uint32_t sw = rcc.CFGR1 & RCC_CFGR1_SW;
    if (sw != sws && switch_ok(sw)) {
        rcc.CFGR1 = (rcc.CFGR1 & ~RCC_CFGR1_SWS) | (sw << RCC_CFGR1_SWS_Pos);
    }
    return &rcc;
}

PWR_TypeDef *fake_pwr(void) {
    if ((pwr.VOSR & PWR_VOSR_VOS) == VOS_RANGE_1 && fault != NO_VOS) {
        pwr.VOSR |= PWR_VOSR_VOSRDY;
    }
    if ((pwr.VOSR & PWR_VOSR_BOOSTEN) && fault != NO_BOOST) {
        pwr.VOSR |= PWR_VOSR_BOOSTRDY;
    }
    return &pwr;
}

FLASH_TypeDef *fake_flash(void) {
    if (fault == NO_LATENCY) {
        flash.ACR &= ~FLASH_ACR_LATENCY;
    }
    return &flash;
}

/* The cache invalidates itself out of reset; it only takes EN once that is done. */
ICACHE_TypeDef *fake_icache(void) {
    if (fault == ICACHE_BUSY) {
        icache.SR |= ICACHE_SR_BUSYF;
    } else {
        icache.SR &= ~ICACHE_SR_BUSYF;
    }
    if (icache.SR & ICACHE_SR_BUSYF) {
        icache.CR &= ~ICACHE_CR_EN;
    }
    return &icache;
}

/* As the chip leaves reset: SYSCLK on MSIS at 4 MHz. Otherwise as the bootloader may leave it: on PLL1 from HSE. */
static void boot(bool from_bootloader, enum fault injected) {
    memset(&rcc, 0, sizeof rcc);
    memset(&pwr, 0, sizeof pwr);
    memset(&flash, 0, sizeof flash);
    icache = (ICACHE_TypeDef){.CR = ICACHE_CR_WAYSEL, .SR = ICACHE_SR_BUSYF};
    rcc.CR = RCC_CR_MSISON | RCC_CR_MSISRDY;
    if (from_bootloader) {
        rcc.CR |= RCC_CR_HSEON | RCC_CR_HSERDY | RCC_CR_PLL1ON | RCC_CR_PLL1RDY;
        rcc.CFGR1 = SW_PLL1 | (SW_PLL1 << RCC_CFGR1_SWS_Pos);
    }
    fault               = injected;
    bootloader_requests = 0;
    bad_switches        = 0;
    SystemCoreClock     = 4000000U;
    if (!setjmp(stopped)) {
        SystemInit();
    }
}

static void test_brings_up_160_mhz(void) {
    for (int from_bootloader = 0; from_bootloader <= 1; from_bootloader++) {
        const char *start = from_bootloader ? "from the bootloader's PLL1" : "from reset";
        boot(from_bootloader, NONE);
        CHECK(bootloader_requests == 0, "%s: asked for the bootloader", start);
        CHECK(SystemCoreClock == 160000000U, "%s: SystemCoreClock %u", start, SystemCoreClock);
        CHECK((rcc.CFGR1 & RCC_CFGR1_SWS) == (SW_PLL1 << RCC_CFGR1_SWS_Pos), "%s: SYSCLK is not on PLL1", start);
        CHECK(bad_switches == 0, "%s: switched to PLL1 before power, flash and HCLK were ready", start);
        CHECK((rcc.CFGR2 & (RCC_CFGR2_HPRE | RCC_CFGR2_PPRE1 | RCC_CFGR2_PPRE2)) == 0 && (rcc.CFGR3 & RCC_CFGR3_PPRE3) == 0, "%s: buses are not at SYSCLK", start);
        CHECK((rcc.PLL1CFGR & (RCC_PLL1CFGR_PLL1SRC | RCC_PLL1CFGR_PLL1M | RCC_PLL1CFGR_PLL1MBOOST | RCC_PLL1CFGR_PLL1REN)) == ((3U << RCC_PLL1CFGR_PLL1SRC_Pos) | (4U << RCC_PLL1CFGR_PLL1M_Pos) | (1U << RCC_PLL1CFGR_PLL1MBOOST_Pos) | RCC_PLL1CFGR_PLL1REN), "%s: PLL1CFGR %08x", start, rcc.PLL1CFGR);
        CHECK(rcc.PLL1DIVR == ((31U << RCC_PLL1DIVR_PLL1N_Pos) | (4U << RCC_PLL1DIVR_PLL1P_Pos) | (1U << RCC_PLL1DIVR_PLL1Q_Pos)), "%s: PLL1DIVR %08x", start, rcc.PLL1DIVR);
        CHECK(flash.ACR & FLASH_ACR_PRFTEN, "%s: prefetch off", start);
        CHECK(icache.CR == (ICACHE_CR_WAYSEL | ICACHE_CR_EN), "%s: instruction cache CR %08x", start, icache.CR);
    }
    printf("clock: 160 MHz from reset and from the bootloader's PLL1\n");
}

/* A cache that stays busy only costs speed. */
static void test_busy_icache_runs_uncached(void) {
    boot(true, ICACHE_BUSY);
    CHECK(bootloader_requests == 0 && SystemCoreClock == 160000000U, "a busy cache stops the boot");
    CHECK(!(icache.CR & ICACHE_CR_EN), "the cache turned on while still invalidating");
}

/* Starting on PLL1 reaches every poll, those that leave PLL1 included. */
static void test_every_stuck_poll_asks_for_the_bootloader(void) {
    for (enum fault f = NONE + 1; f < ICACHE_BUSY; f++) {
        boot(true, f);
        uint32_t sws = (rcc.CFGR1 & RCC_CFGR1_SWS) >> RCC_CFGR1_SWS_Pos;
        CHECK(bootloader_requests == 1, "%s: %d bootloader requests", names[f], bootloader_requests);
        CHECK(SystemCoreClock == 4000000U, "%s: SystemCoreClock %u", names[f], SystemCoreClock);
        CHECK(f <= PLL1_STAYS_LOCKED || sws == 0, "%s: SYSCLK left MSIS", names[f]);
        CHECK(bad_switches == 0, "%s: switched to PLL1 before power, flash and HCLK were ready", names[f]);
    }
    printf("clock: each of %d stuck polls gives up and asks for the bootloader\n", ICACHE_BUSY - 1);
}

int main(void) {
    /* A poll that never gives up hangs the test instead of failing a check. */
    alarm(60);
    test_brings_up_160_mhz();
    test_every_stuck_poll_asks_for_the_bootloader();
    test_busy_icache_runs_uncached();
    printf(failures ? "clock: %d FAILED\n" : "clock: all passed\n", failures);
    return failures != 0;
}
