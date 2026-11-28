#include <stm32u5xx.h>
#include <string.h>

#include "bootloader.h"
#include "hall.h"
#include "matrix.h"
#include "physical.h"
#include "scan_map.h"
#include "scan_select.h"
#include "scan_stats.h"
#include "timer.h"
#include "usb.h"
#include "wait.h"

/*
 * Analog matrix of the split space bar Wooting 60HE v2 for QMK's lite custom
 * matrix. It samples the sensors the way the stock 2.13.1 application does
 * in Tachyon mode, as its register writes read under emulation:
 *
 * - ADC1 runs on PLL2R, 25 MHz HSE / 2 * 22 / 5 = 55 MHz, at 12 bits with a
 *   6 cycle sample time and no oversampling, after a linearity calibration.
 * - All four bank lines are low, so each mux address puts one sensor of
 *   every bank on that bank's channel. A scan reads the addresses in order.
 * - TIM1's compare 1 triggers ADC1's regular sequence through TRGO, external
 *   trigger 9, as stock's does: channels 1 to 4 back to back. Stock's GPDMA
 *   takes each reading off the one data register as its rank ends; here the
 *   first rank's end of conversion interrupt does, polling EOC for the other
 *   three. A build that left the readings in the data register until the
 *   sequence ended stopped on the board after the first rank, with EOC set,
 *   no EOS or OVR and ADSTART high, so no rank waits on an unread reading.
 *   An overrun is a fault. TIM1 counts from the address's selection: 2 us, or
 *   6 us if the key read last on one of its banks had a filtered field past
 *   its rest, as stock waits. TIM1 counts tenths of a microsecond, so a scan
 *   can wait for its slot exactly; TIM2 counts microseconds for the Hall
 *   code's timing and the scan's pace.
 * - At boot each key takes 100 readings, one software-started sequence 1 us
 *   after the last, the first 149 us after selecting the address, or 254 us
 *   for the very first, polled with DWT waits, each rank's reading taken as
 *   it ends. As stock does, the channels are preselected and the sequence set
 *   before the linearity calibration. Stock calibrates the same way
 *   key by key, a bank at a time; here the four banks of an address
 *   calibrate together, with all bank lines low as they scan.
 *
 * After boot the scan runs in the ADC interrupt, beside QMK's main loop, one
 * interrupt per address. It reads the address's keys, selects and triggers
 * the next address, then works out the keys' travel while TIM1 counts, as
 * stock does. It owns the Hall state from then on, and runs the rest
 * relearning at the end of each scan. A scan starts every 125 us, the
 * high-speed USB poll interval, or as soon as the last one finishes if that
 * takes longer.
 *
 * A scan whose keys differ from the last scan queued, in the switches or in
 * which of A and D leads, goes into a queue of FRAMES scans. matrix_scan
 * applies one at a time, stopping at the first that changes the matrix, so
 * a press shorter than QMK's loop still reaches it. Scans that change
 * nothing take no room, so the queue only fills when QMK falls 16 changes
 * behind; the scan then waits for matrix_scan.
 *
 * Every wait on the hardware is bounded. If the ADC does not come up, or a
 * sequence stops between ranks, never finishes or overruns, every key reads as released and the ADC is set
 * up again RETRY_MS later. Keys keep their rest calibration across that, and
 * a key held while the ADC comes back reads as pressed once it is past the
 * actuation point again. If no scan has finished since power-on after
 * GIVE_UP_ATTEMPTS tries, the scanner cannot work on this board, and the
 * firmware hands over to Wooting's bootloader so it can be flashed again.
 * The first fault and the registers that tell its cause stay in the scan
 * report until then, as scan_stats.h lays out.
 */
#define SPLIT_SPACE true

#define TICKS_PER_US 10U
#define ADDRESS_SETTLE_US 2U
#define ACTIVE_SETTLE_US 6U
#define SCAN_PERIOD_US 125U
#define BOOT_FIRST_SETTLE_US 254U
#define BOOT_SETTLE_US 149U
#define BOOT_SAMPLE_US 1U

/* 160 MHz / 16 for TIM1, / 160 for TIM2. Stock's one-pulse TIM1 reloads 11 counts past its compare. */
#define TIM1_PRESCALER 15U
#define TIM2_PRESCALER 159U
#define TIM1_ARR_PAST_COMPARE 11U
#define TIM1_MMS_COMPARE_PULSE 3U
#define TIM1_OC1M_PWM1 6U
#define EXTSEL_TIM1_TRGO 9U

_Static_assert((TIM1_PRESCALER + 1U) * TICKS_PER_US == 160U, "TIM1 ticks are tenths of a microsecond at 160 MHz");

#define FRAMES 16U
#define WATCHDOG_MS 5U

/* Below USB and SysTick, so their interrupts wait for none of the scan's work, and above the LED driver. */
#define SCAN_IRQ_PRIORITY 1U

#define RETRY_MS 2000U
#define GIVE_UP_ATTEMPTS 3U
#define PLL_TIMEOUT_US 2000U
#define LDO_TIMEOUT_US 1000U
#define CALIBRATION_TIMEOUT_US 50000U
#define READY_TIMEOUT_US 1000U
#define STOP_TIMEOUT_US 1000U
#define CONVERSION_TIMEOUT_US 100U
/* A rank takes about 0.35 us at 55 MHz; this only bounds a fault, which the scan interrupt waits out. */
#define RANK_TIMEOUT_US 5U

/* PLL2 from HSE: M=2 gives 12.5 MHz in the 8 to 16 MHz range, N=22 a 275 MHz VCO, R=5 55 MHz. */
#define PLL2_SRC_HSE 3U
#define PLL2_RGE_8_16MHZ 3U
#define PLL2_M 2U
#define PLL2_N 22U
#define PLL2_P 2U
#define PLL2_Q 2U
#define PLL2_R 5U
#define ADCDACSEL_PLL2R 2U

/* 6 ADC clock cycles. */
#define SAMPLE_TIME 1U

/* The keymap's config.h sets the profile and the Rappy Snappy pair. */
static const hall_config_t profile = {
    .actuation            = HALL_ACTUATION,
    .rt_press             = HALL_RT_PRESS,
    .rt_release           = HALL_RT_RELEASE,
    .rapid_trigger        = HALL_RAPID_TRIGGER,
    .rt_ends_at_actuation = HALL_RT_ENDS_AT_ACTUATION,
};

#define NO_CELL 0xFFU

#define INPUTS (SCAN_SELECT_BANKS * SCAN_SELECT_ADDRESSES)

enum { IDLE, RUNNING, PAUSED, FAULT };

/* Where the scanner first failed, as scan_stats.h numbers them. */
enum {
    STAGE_NONE,
    STAGE_ADC_STOP,
    STAGE_PLL2,
    STAGE_LDO,
    STAGE_CALIBRATION,
    STAGE_READY,
    STAGE_BOOT_SEQUENCE,
    STAGE_BOOT_OVERRUN,
    STAGE_NO_COMPARE,
    STAGE_NO_SEQUENCE,
    STAGE_NO_INTERRUPT,
    STAGE_SCAN_OVERRUN,
    STAGE_SCAN_RANK,
};

typedef struct {
    uint8_t  stage;
    uint8_t  start;
    uint16_t tim1_sr;
    uint16_t tim1_cr1;
    uint16_t tim1_cnt;
    uint16_t tim1_ccr1;
    uint32_t at_us;
    uint32_t adc_isr;
    uint32_t adc_cr;
    uint32_t samples;
} fault_t;

/* One sequence of a scan: a mux address and the banks with a key there. */
typedef struct {
    uint8_t address;
    uint8_t banks;
} step_t;

typedef struct {
    uint64_t pressed;
    uint8_t  lead;
} frame_t;

/* What the interrupt counts, published for the foreground at the end of each scan. */
typedef struct {
    uint64_t busy_cycles;
    uint32_t scans;
    uint32_t late;
    uint32_t waits;
    uint32_t longest_us;
} counts_t;

/* Written by the ADC interrupt once scanning runs, and by the foreground only while it is off. */
static hall_key_t   keys[INPUTS];
static hall_learn_t learn;
static step_t       steps[SCAN_SELECT_ADDRESSES];
static uint8_t      step_count;
static uint8_t      position;
static uint8_t      pending_banks;
static uint32_t     pressed[INPUTS / 32];
static frame_t      last_queued;
static uint32_t     scan_started_us;
static uint32_t     next_slot_us;
static bool         first_scan;
static counts_t     counting;

static frame_t           frames[FRAMES];
static volatile uint8_t  frames_head;
static volatile uint8_t  frames_tail;
static volatile uint8_t  scan_state;
static volatile uint32_t samples;
static volatile uint8_t  scan_fault;
static counts_t          published;
static volatile uint32_t published_seq;

/* Foreground only. */
static uint8_t  cells[INPUTS];
static uint8_t  snappy_a = NO_CELL;
static uint8_t  snappy_b = NO_CELL;
static uint8_t  snappy_state;
static bool     adc_ok;
static uint32_t last_attempt;
static uint32_t watched_samples;
static uint32_t watched_since;
static frame_t  applied;
static bool     applied_gaming;
static uint16_t faults;
static uint8_t  failed_starts;
static bool     scanned;
static uint32_t loops;
static uint32_t last_loop_us;
static uint32_t longest_loop_us;
static uint8_t  starts;
static uint8_t  last_stage;
static fault_t  first_fault;
/* The keys before Rappy Snappy, as of the last scan applied, and those that went down since the lighting last asked. */
static matrix_row_t physical[MATRIX_ROWS];
static matrix_row_t physical_presses[MATRIX_ROWS];

/*
 * Waits at least timeout_us by TIM2, which runs from matrix_init_custom on,
 * before any wait. The count wraps, so only the elapsed time is compared. The
 * register is read once more after the deadline: an interrupt that kept the
 * wait from looking until then does not turn a set bit into a timeout.
 */
static bool wait_for(volatile uint32_t *reg, uint32_t mask, uint32_t want, uint32_t timeout_us) {
    if ((*reg & mask) == want) {
        return true;
    }
    uint32_t since = TIM2->CNT;
    while (TIM2->CNT - since <= timeout_us) {
        if ((*reg & mask) == want) {
            return true;
        }
    }
    return (*reg & mask) == want;
}

/* Sets ADC_CR bits the way LL does, without writing back the set-only bits it read. */
static void adc_cr_set(uint32_t bits) {
    uint32_t keep = ADC1->CR & ~(ADC_CR_ADCAL | ADC_CR_JADSTP | ADC_CR_ADSTP | ADC_CR_JADSTART | ADC_CR_ADSTART | ADC_CR_ADDIS | ADC_CR_ADEN);
    ADC1->CR      = keep | bits;
}

static void pins_init(void) {
    RCC->AHB2ENR1 |= RCC_AHB2ENR1_GPIOAEN | RCC_AHB2ENR1_GPIOCEN;
    (void)RCC->AHB2ENR1;

    GPIOA->BSRR = GPIO_BSRR_BS15 | GPIO_BSRR_BR0 | GPIO_BSRR_BR1 | GPIO_BSRR_BR4 | GPIO_BSRR_BR5;
    GPIOC->BSRR = GPIO_BSRR_BS10 | GPIO_BSRR_BS11 | GPIO_BSRR_BS12;

    const uint32_t a_out = (1U << 0) | (1U << 1) | (1U << 4) | (1U << 5) | (1U << 15);
    const uint32_t c_out = (1U << 10) | (1U << 11) | (1U << 12);
    const uint32_t c_in  = (1U << 0) | (1U << 1) | (1U << 2) | (1U << 3);
    for (uint32_t pin = 0; pin < 16; pin++) {
        uint32_t two = 3UL << (pin * 2);
        if (a_out & (1U << pin)) {
            GPIOA->MODER   = (GPIOA->MODER & ~two) | (1UL << (pin * 2));
            GPIOA->OSPEEDR = GPIOA->OSPEEDR | two;
            GPIOA->PUPDR   = GPIOA->PUPDR & ~two;
            GPIOA->OTYPER  = GPIOA->OTYPER & ~(1UL << pin);
        }
        if (c_out & (1U << pin)) {
            GPIOC->MODER   = (GPIOC->MODER & ~two) | (1UL << (pin * 2));
            GPIOC->OSPEEDR = GPIOC->OSPEEDR | two;
            GPIOC->PUPDR   = GPIOC->PUPDR & ~two;
            GPIOC->OTYPER  = GPIOC->OTYPER & ~(1UL << pin);
        }
        if (c_in & (1U << pin)) {
            GPIOC->MODER = GPIOC->MODER | two;
            GPIOC->PUPDR = GPIOC->PUPDR & ~two;
        }
    }
}

static bool adc_stop(void) {
    if (ADC1->CR & ADC_CR_JADSTART) {
        adc_cr_set(ADC_CR_JADSTP);
        if (!wait_for(&ADC1->CR, ADC_CR_JADSTP, 0, STOP_TIMEOUT_US)) {
            return false;
        }
    }
    if (ADC1->CR & ADC_CR_ADSTART) {
        adc_cr_set(ADC_CR_ADSTP);
        if (!wait_for(&ADC1->CR, ADC_CR_ADSTP, 0, STOP_TIMEOUT_US)) {
            return false;
        }
    }
    if (ADC1->CR & ADC_CR_ADEN) {
        adc_cr_set(ADC_CR_ADDIS);
        if (!wait_for(&ADC1->CR, ADC_CR_ADEN, 0, STOP_TIMEOUT_US)) {
            return false;
        }
    }
    return true;
}

/* As stock: PLL2 off, its dividers, the fractional latch set with a zero fraction, on. */
static bool pll2_init(void) {
    RCC->CR &= ~RCC_CR_PLL2ON;
    if (!wait_for(&RCC->CR, RCC_CR_PLL2RDY, 0, PLL_TIMEOUT_US)) {
        return false;
    }
    RCC->PLL2CFGR = (PLL2_SRC_HSE << RCC_PLL2CFGR_PLL2SRC_Pos) | (PLL2_RGE_8_16MHZ << RCC_PLL2CFGR_PLL2RGE_Pos) | ((PLL2_M - 1U) << RCC_PLL2CFGR_PLL2M_Pos) | RCC_PLL2CFGR_PLL2REN;
    RCC->PLL2DIVR = ((PLL2_N - 1U) << RCC_PLL2DIVR_PLL2N_Pos) | ((PLL2_P - 1U) << RCC_PLL2DIVR_PLL2P_Pos) | ((PLL2_Q - 1U) << RCC_PLL2DIVR_PLL2Q_Pos) | ((PLL2_R - 1U) << RCC_PLL2DIVR_PLL2R_Pos);
    RCC->PLL2FRACR = 0;
    RCC->PLL2CFGR |= RCC_PLL2CFGR_PLL2FRACEN;
    RCC->CR |= RCC_CR_PLL2ON;
    return wait_for(&RCC->CR, RCC_CR_PLL2RDY, RCC_CR_PLL2RDY, PLL_TIMEOUT_US);
}

/* Returns the stage that failed, or STAGE_NONE. */
static uint8_t adc_init(void) {
    RCC->AHB3ENR |= RCC_AHB3ENR_PWREN;
    (void)RCC->AHB3ENR;
    PWR->SVMCR |= PWR_SVMCR_ASV;

    RCC->AHB2ENR1 |= RCC_AHB2ENR1_ADC12EN;
    (void)RCC->AHB2ENR1;
    if (!adc_stop()) {
        return STAGE_ADC_STOP;
    }
    if (!pll2_init()) {
        return STAGE_PLL2;
    }
    RCC->CCIPR3 = (RCC->CCIPR3 & ~RCC_CCIPR3_ADCDACSEL) | (ADCDACSEL_PLL2R << RCC_CCIPR3_ADCDACSEL_Pos);
    if (!(ADC2->CR & ADC_CR_ADEN)) {
        ADC12_COMMON->CCR &= ~(ADC_CCR_PRESC | ADC_CCR_DUAL);
    }

    ADC1->CR = 0;
    ADC1->CR = ADC_CR_ADVREGEN;
    if (!wait_for(&ADC1->ISR, ADC_ISR_LDORDY, ADC_ISR_LDORDY, LDO_TIMEOUT_US)) {
        return STAGE_LDO;
    }

    scan_select_sequence();
    ADC1->CR = ADC_CR_ADVREGEN | ADC_CR_ADCALLIN | ADC_CR_ADCAL;
    if (!wait_for(&ADC1->CR, ADC_CR_ADCAL, 0, CALIBRATION_TIMEOUT_US)) {
        return STAGE_CALIBRATION;
    }

    ADC1->CFGR1  = ADC_CFGR1_RES_0;
    ADC1->CFGR2  = 0;
    ADC1->SMPR1  = (SAMPLE_TIME << ADC_SMPR1_SMP1_Pos) | (SAMPLE_TIME << ADC_SMPR1_SMP2_Pos) | (SAMPLE_TIME << ADC_SMPR1_SMP3_Pos) | (SAMPLE_TIME << ADC_SMPR1_SMP4_Pos);
    ADC1->DIFSEL = 0;

    ADC1->ISR = ADC_ISR_ADRDY;
    adc_cr_set(ADC_CR_ADEN);
    if (!wait_for(&ADC1->ISR, ADC_ISR_ADRDY, ADC_ISR_ADRDY, READY_TIMEOUT_US)) {
        return STAGE_READY;
    }
    ADC1->ISR = ADC_ISR_ADRDY;
    return STAGE_NONE;
}

/* Takes whatever reading a stopped or stray sequence left in the data register, and clears the flags for the next sequence. */
static void drain(void) {
    for (uint8_t i = 0; i < SCAN_SELECT_BANKS && (ADC1->ISR & ADC_ISR_EOC); i++) {
        (void)SCAN_SELECT_DR;
    }
    ADC1->ISR = ADC_ISR_EOS | ADC_ISR_EOSMP | ADC_ISR_OVR;
}

/*
 * A sequence's readings in bank order, each read off the data register as
 * its rank's EOC sets, which clears it for the next rank. Returns whether
 * every rank ended, and none overran.
 */
static bool take_readings(uint16_t raw[SCAN_SELECT_BANKS]) {
    for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
        if (!wait_for(&ADC1->ISR, ADC_ISR_EOC, ADC_ISR_EOC, RANK_TIMEOUT_US)) {
            return false;
        }
        raw[bank] = (uint16_t)SCAN_SELECT_DR;
    }
    return !(ADC1->ISR & ADC_ISR_OVR);
}

/* One software-started sequence: a reading of every bank at the selected address. Returns the stage that failed, or STAGE_NONE. */
static uint8_t convert(uint16_t raw[SCAN_SELECT_BANKS]) {
    drain();
    adc_cr_set(ADC_CR_ADSTART);
    if (!take_readings(raw)) {
        return ADC1->ISR & ADC_ISR_OVR ? STAGE_BOOT_OVERRUN : STAGE_BOOT_SEQUENCE;
    }
    return wait_for(&ADC1->CR, ADC_CR_ADSTART, 0, CONVERSION_TIMEOUT_US) ? STAGE_NONE : STAGE_BOOT_SEQUENCE;
}

static uint16_t now_us(void) {
    return (uint16_t)TIM2->CNT;
}

/*
 * The boot calibration: each address's keys read in quick bursts as the
 * inputs settle. A retry only calibrates keys that never finished. Returns
 * the stage that failed, or STAGE_NONE.
 */
static uint8_t calibrate(void) {
    uint32_t settle = BOOT_FIRST_SETTLE_US;
    for (uint8_t s = 0; s < step_count; s++) {
        const step_t *step = &steps[s];
        uint8_t       todo = 0;
        for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
            hall_key_t *key = &keys[bank * SCAN_SELECT_ADDRESSES + step->address];
            if ((step->banks >> bank & 1U) && !key->calibrated) {
                hall_key_reset(key);
                todo |= (uint8_t)(1U << bank);
            }
        }
        if (!todo) {
            continue;
        }
        scan_select_address(step->address);
        wait_us(settle);
        for (uint8_t sample = 0; sample < HALL_BOOT_SAMPLES; sample++) {
            uint16_t raw[SCAN_SELECT_BANKS];
            if (sample > 0) {
                wait_us(BOOT_SAMPLE_US);
            }
            uint8_t stage = convert(raw);
            if (stage) {
                return stage;
            }
            for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
                if (todo >> bank & 1U) {
                    hall_key_update(&keys[bank * SCAN_SELECT_ADDRESSES + step->address], &profile, raw[bank], now_us());
                }
            }
        }
        settle = BOOT_SETTLE_US;
    }
    return STAGE_NONE;
}

/*
 * TIM1 and TIM2 are the scanner's alone. Each starts from an RCC reset, so
 * whatever the bootloader left in them, slave modes, interrupts or a
 * running count, is gone.
 */
static void tim1_init(void) {
    RCC->APB2ENR |= RCC_APB2ENR_TIM1EN;
    RCC->APB2RSTR |= RCC_APB2RSTR_TIM1RST;
    RCC->APB2RSTR &= ~RCC_APB2RSTR_TIM1RST;
    (void)RCC->APB2ENR;

    TIM1->PSC   = TIM1_PRESCALER;
    TIM1->RCR   = 0;
    TIM1->EGR   = TIM_EGR_UG;
    TIM1->SMCR  = 0;
    TIM1->CR1   = TIM_CR1_OPM;
    TIM1->CR2   = TIM1_MMS_COMPARE_PULSE << TIM_CR2_MMS_Pos;
    TIM1->CCMR1 = TIM1_OC1M_PWM1 << TIM_CCMR1_OC1M_Pos;
    TIM1->CCER  = 0;
}

/* A free-running 1 MHz up-count on the internal clock. Set up once at boot, so it runs on across ADC retries. */
static void tim2_init(void) {
    RCC->APB1ENR1 |= RCC_APB1ENR1_TIM2EN;
    RCC->APB1RSTR1 |= RCC_APB1RSTR1_TIM2RST;
    RCC->APB1RSTR1 &= ~RCC_APB1RSTR1_TIM2RST;
    (void)RCC->APB1ENR1;

    TIM2->PSC = TIM2_PRESCALER;
    TIM2->ARR = 0xFFFFFFFFU;
    TIM2->EGR = TIM_EGR_UG;
    TIM2->SR  = 0;
    TIM2->CR1 = TIM_CR1_CEN;
}

/* Starts the sequence at the selected address `ticks` tenths of a microsecond from now, the way stock restarts TIM1. */
static void trigger(uint32_t ticks) {
    TIM1->CR1  = TIM_CR1_OPM;
    TIM1->SR   = (uint32_t)~(TIM_SR_CC1IF | TIM_SR_UIF);
    TIM1->ARR  = ticks + TIM1_ARR_PAST_COMPARE;
    TIM1->CNT  = 0;
    TIM1->CCR1 = ticks;
    drain();
    adc_cr_set(ADC_CR_ADSTART);
    TIM1->CR1 = TIM_CR1_OPM | TIM_CR1_CEN;
}

/*
 * Selects an address and returns how long it settles before its sequence:
 * 2 us, or 6 us if a key on one of its banks was past rest when read last,
 * which stock tracks bank by bank.
 */
static uint32_t select_address(const step_t *step) {
    scan_select_address(step->address);
    uint32_t ticks = (pending_banks & step->banks ? ACTIVE_SETTLE_US : ADDRESS_SETTLE_US) * TICKS_PER_US;
    pending_banks  = (uint8_t)(pending_banks & ~step->banks);
    return ticks;
}

/* The first conversion of a scan waits for the scan's 125 us slot as well as for its input. */
static void begin_scan(bool on_schedule) {
    uint32_t ticks = select_address(&steps[0]);
    uint32_t now   = TIM2->CNT;
    int32_t  ahead = (int32_t)(next_slot_us - now);
    if (ahead > (int32_t)SCAN_PERIOD_US) {
        ahead = SCAN_PERIOD_US;
    }
    if (on_schedule && ahead > 0 && (uint32_t)ahead * TICKS_PER_US > ticks) {
        ticks = (uint32_t)ahead * TICKS_PER_US;
    } else if (on_schedule && !first_scan && ahead * (int32_t)TICKS_PER_US < (int32_t)ticks) {
        counting.late++;
    }
    uint32_t start = now + ticks / TICKS_PER_US;
    if (!first_scan && start - scan_started_us > counting.longest_us) {
        counting.longest_us = start - scan_started_us;
    }
    first_scan      = false;
    scan_started_us = start;
    next_slot_us    = start + SCAN_PERIOD_US;
    position        = 0;
    trigger(ticks);
}

static bool frame_free(void) {
    return (uint8_t)(frames_head - frames_tail) < FRAMES;
}

static void publish_counts(void) {
    published_seq++;
    __DMB();
    published = counting;
    __DMB();
    published_seq++;
}

static bool pressed_now(uint8_t input) {
    return pressed[input >> 5] >> (input & 31U) & 1U;
}

static void end_scan(void) {
    frame_t frame;
    frame.pressed = (uint64_t)pressed[1] << 32 | pressed[0];
    frame.lead    = HALL_SNAPPY_LEVEL;
    if (snappy_a != NO_CELL && snappy_b != NO_CELL && pressed_now(snappy_a) && pressed_now(snappy_b)) {
        frame.lead = hall_snappy_lead(keys[snappy_a].depth, keys[snappy_b].depth);
    }
    if (frame.pressed != last_queued.pressed || frame.lead != last_queued.lead) {
        frames[frames_head % FRAMES] = frame;
        __DMB();
        frames_head++;
        last_queued = frame;
    }
    counting.scans++;
    scanned = true;
    if (frame_free()) {
        begin_scan(true);
    } else {
        scan_state = PAUSED;
        counting.waits++;
    }
    publish_counts();
    hall_learn_scan(&learn, keys, INPUTS, timer_read32());
}

/* Entered as a sequence's first rank ends. It takes the four readings as they end, then moves the scan on. */
static void scan_interrupt(void) {
    uint32_t isr = ADC1->ISR;
    if (!(isr & ADC_ISR_EOC)) {
        if (scan_state == PAUSED && frame_free()) {
            scan_state = RUNNING;
            begin_scan(false);
        }
        return;
    }
    if (scan_state != RUNNING || scan_fault) {
        /* Reading it clears EOC, so it does not interrupt again, and leaves the flags for the fault report. */
        (void)SCAN_SELECT_DR;
        return;
    }

    uint16_t      raw[SCAN_SELECT_BANKS];
    const step_t *step = &steps[position];
    if (!take_readings(raw)) {
        scan_fault = ADC1->ISR & ADC_ISR_OVR ? STAGE_SCAN_OVERRUN : STAGE_SCAN_RANK;
        return;
    }
    ADC1->ISR = ADC_ISR_EOS | ADC_ISR_EOSMP;
    samples++;
    for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
        if ((step->banks >> bank & 1U) && hall_key_sample(&keys[bank * SCAN_SELECT_ADDRESSES + step->address], raw[bank])) {
            pending_banks |= (uint8_t)(1U << bank);
        }
    }
    bool last = ++position == step_count;
    if (!last) {
        trigger(select_address(&steps[position]));
    }
    uint16_t now = now_us();
    for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
        if (step->banks >> bank & 1U) {
            uint8_t   input = (uint8_t)(bank * SCAN_SELECT_ADDRESSES + step->address);
            uint32_t  bit   = 1UL << (input & 31U);
            uint32_t *word  = &pressed[input >> 5];
            *word           = hall_key_travel(&keys[input], &profile, now) ? *word | bit : *word & ~bit;
        }
    }
    if (last) {
        end_scan();
    }
}

void ADC1_2_IRQHandler(void) {
    uint32_t entered = DWT->CYCCNT;
    scan_interrupt();
    counting.busy_cycles += DWT->CYCCNT - entered;
}

/* Stops the scan and the ADC. Afterwards the foreground owns the Hall state again. */
static void stop(void) {
    NVIC_DisableIRQ(ADC1_2_IRQn);
    TIM1->CR1 &= ~TIM_CR1_CEN;
    ADC1->IER = 0;
    adc_stop();
    NVIC_ClearPendingIRQ(ADC1_2_IRQn);
    scan_state  = IDLE;
    frames_tail = frames_head;
}

/* Keeps the registers that tell a fault's cause, for the first one since power-on. */
static void note_fault(uint8_t stage) {
    last_stage = stage;
    if (first_fault.stage) {
        return;
    }
    first_fault = (fault_t){
        .stage     = stage,
        .start     = starts,
        .tim1_sr   = (uint16_t)TIM1->SR,
        .tim1_cr1  = (uint16_t)TIM1->CR1,
        .tim1_cnt  = (uint16_t)TIM1->CNT,
        .tim1_ccr1 = (uint16_t)TIM1->CCR1,
        .at_us     = TIM2->CNT,
        .adc_isr   = ADC1->ISR,
        .adc_cr    = ADC1->CR,
        .samples   = samples,
    };
}

/*
 * Why a running scan stopped, from the state it stopped in: a reading that
 * was never taken, a TIM1 compare that started no sequence, or a TIM1 that
 * never compared.
 */
static uint8_t stall_stage(void) {
    uint32_t isr = ADC1->ISR;
    if (isr & ADC_ISR_OVR) {
        return STAGE_SCAN_OVERRUN;
    }
    if (isr & ADC_ISR_EOC) {
        return STAGE_NO_INTERRUPT;
    }
    return TIM1->SR & TIM_SR_CC1IF ? STAGE_NO_SEQUENCE : STAGE_NO_COMPARE;
}

/* Every bank line goes high first, then all go low together as the calibration starts. */
static void start(void) {
    if (!scanned && failed_starts >= GIVE_UP_ATTEMPTS) {
        bootloader_jump();
    }
    last_attempt = timer_read32();
    stop();
    pins_init();
    for (uint8_t i = 0; i < INPUTS; i++) {
        hall_key_release(&keys[i]);
    }
    pressed[0]    = 0;
    pressed[1]    = 0;
    last_queued   = (frame_t){0};
    applied       = (frame_t){0};
    snappy_state  = 0;
    pending_banks = 0;
    scan_fault    = STAGE_NONE;
    samples       = 0;
    starts        = (uint8_t)(starts + (starts < 0xFFU));
    tim1_init();
    uint8_t stage = adc_init();
    if (!stage) {
        scan_select_banks();
        stage = calibrate();
    }
    adc_ok = !stage;
    if (!adc_ok) {
        note_fault(stage);
        adc_stop();
        failed_starts++;
        return;
    }

    ADC1->CFGR1 = ADC_CFGR1_RES_0 | (EXTSEL_TIM1_TRGO << ADC_CFGR1_EXTSEL_Pos) | ADC_CFGR1_EXTEN_0;
    drain();
    ADC1->IER       = ADC_IER_EOCIE;
    watched_samples = 0;
    watched_since   = timer_read32();
    first_scan      = true;
    next_slot_us    = TIM2->CNT;
    scan_state      = RUNNING;
    begin_scan(true);
    NVIC_SetPriority(ADC1_2_IRQn, SCAN_IRQ_PRIORITY);
    NVIC_EnableIRQ(ADC1_2_IRQn);
}

void matrix_init_custom(void) {
    step_count = 0;
    for (uint8_t i = 0; i < INPUTS; i++) {
        hall_key_reset(&keys[i]);
        cells[i] = NO_CELL;
    }
    for (uint8_t address = 0; address < SCAN_SELECT_ADDRESSES; address++) {
        step_t *step = &steps[step_count];
        *step        = (step_t){.address = address};
        for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
            uint8_t row, col, input = (uint8_t)(bank * SCAN_SELECT_ADDRESSES + address);
            if (!scan_map_cell(bank, address, SPLIT_SPACE, &row, &col)) {
                continue;
            }
            cells[input] = (uint8_t)(row << 4 | col);
            step->banks |= (uint8_t)(1U << bank);
            if (row == HALL_SNAPPY_A_ROW && col == HALL_SNAPPY_A_COL) {
                snappy_a = input;
            }
            if (row == HALL_SNAPPY_B_ROW && col == HALL_SNAPPY_B_COL) {
                snappy_b = input;
            }
        }
        if (step->banks) {
            step_count++;
        }
    }
    memset(&learn, 0, sizeof learn);
    counting        = (counts_t){0};
    faults          = 0;
    failed_starts   = 0;
    starts          = 0;
    last_stage      = STAGE_NONE;
    first_fault     = (fault_t){0};
    scanned         = false;
    loops           = 0;
    longest_loop_us = 0;
    publish_counts();
    tim2_init();
    start();
}

/* A scan that stops making progress, as with a conversion that never ends, is a fault too. */
static bool stalled(void) {
    if (scan_state != RUNNING) {
        return false;
    }
    uint32_t seen = samples;
    if (seen != watched_samples) {
        watched_samples = seen;
        watched_since   = timer_read32();
        return false;
    }
    return timer_elapsed32(watched_since) >= WATCHDOG_MS;
}

static void note_physical(const matrix_row_t raw[]) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        physical_presses[row] |= raw[row] & ~physical[row];
        physical[row] = raw[row];
    }
}

bool wooting_physical_down(void) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        if (physical[row]) {
            return true;
        }
    }
    return false;
}

void wooting_physical_presses(matrix_row_t presses[MATRIX_ROWS]) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        presses[row] |= physical_presses[row];
        physical_presses[row] = 0;
    }
}

static void set_cell(matrix_row_t rows[], uint8_t input, bool on) {
    matrix_row_t bit = (matrix_row_t)1 << (cells[input] & 0x0F);
    rows[cells[input] >> 4] = on ? rows[cells[input] >> 4] | bit : rows[cells[input] >> 4] & ~bit;
}

/* Puts a scan's switches in physical and, through Rappy Snappy in gaming mode, in the matrix. Returns whether the matrix changed. */
static bool apply(const frame_t *frame, matrix_row_t current_matrix[]) {
    matrix_row_t raw[MATRIX_ROWS] = {0}, next[MATRIX_ROWS];
    for (uint64_t left = frame->pressed; left; left &= left - 1) {
        set_cell(raw, (uint8_t)__builtin_ctzll(left), true);
    }
    memcpy(next, raw, sizeof next);
    applied_gaming = wooting_usb_gaming();
    if (snappy_a != NO_CELL && snappy_b != NO_CELL && applied_gaming) {
        bool a_on = frame->pressed >> snappy_a & 1U;
        bool b_on = frame->pressed >> snappy_b & 1U;
        hall_rappy_snappy(&a_on, &b_on, frame->lead, &snappy_state);
        set_cell(next, snappy_a, a_on);
        set_cell(next, snappy_b, b_on);
    }
    note_physical(raw);
    if (memcmp(next, current_matrix, sizeof next) == 0) {
        return false;
    }
    memcpy(current_matrix, next, sizeof next);
    return true;
}

static void note_loop(void) {
    uint32_t now = TIM2->CNT;
    if (loops++ > 0 && now - last_loop_us > longest_loop_us) {
        longest_loop_us = now - last_loop_us;
    }
    last_loop_us = now;
}

bool matrix_scan_custom(matrix_row_t current_matrix[]) {
    note_loop();
    uint8_t stage = adc_ok ? scan_fault : STAGE_NONE;
    if (adc_ok && !stage && stalled()) {
        stage = stall_stage();
    }
    if (stage) {
        note_fault(stage);
        stop();
        adc_ok       = false;
        last_attempt = timer_read32();
        faults++;
        failed_starts++;
    }
    if (!adc_ok && timer_elapsed32(last_attempt) >= RETRY_MS) {
        start();
    }
    if (!adc_ok) {
        applied = (frame_t){0};
        return apply(&applied, current_matrix);
    }

    /* Only the scans queued so far, so a foreground slower than the scan still returns. */
    uint8_t head = frames_head;
    while (frames_tail != head) {
        __DMB();
        applied = frames[frames_tail % FRAMES];
        __DMB();
        frames_tail++;
        if (scan_state == PAUSED) {
            NVIC_SetPendingIRQ(ADC1_2_IRQn);
        }
        if (apply(&applied, current_matrix)) {
            return true;
        }
    }
    /* Nothing new from the switches, but gaming mode changes what the same keys give. */
    if (wooting_usb_gaming() != applied_gaming) {
        return apply(&applied, current_matrix);
    }
    return false;
}

static void put16(uint8_t *at, uint32_t value) {
    value = value > 0xFFFFU ? 0xFFFFU : value;
    at[0] = (uint8_t)value;
    at[1] = (uint8_t)(value >> 8);
}

static void put32(uint8_t *at, uint32_t value) {
    for (uint8_t i = 0; i < 4; i++) {
        at[i] = (uint8_t)(value >> (8 * i));
    }
}

void wooting_scan_stats(uint8_t report[WOOTING_SCAN_STATS_SIZE]) {
    counts_t copy;
    uint32_t seq;
    do {
        seq = published_seq;
        __DMB();
        copy = published;
        __DMB();
    } while ((seq & 1U) || seq != published_seq);

    uint32_t per_us = SystemCoreClock / 1000000U;
    memset(report, 0, WOOTING_SCAN_STATS_SIZE);
    report[0] = 2;
    report[1] = adc_ok ? scan_state : (uint8_t)(faults ? FAULT : IDLE);
    put16(report + 2, faults);
    put32(report + 4, TIM2->CNT);
    put32(report + 8, copy.scans);
    put32(report + 12, copy.late);
    put32(report + 16, copy.waits);
    put32(report + 20, (uint32_t)(copy.busy_cycles / (per_us ? per_us : 1U)));
    put32(report + 24, loops);
    put16(report + 28, copy.longest_us);
    put16(report + 30, longest_loop_us);
    report[32] = first_fault.stage;
    report[33] = first_fault.start;
    report[34] = last_stage;
    report[35] = starts;
    put32(report + 36, first_fault.at_us);
    put32(report + 40, first_fault.adc_isr);
    put32(report + 44, first_fault.adc_cr);
    put16(report + 48, first_fault.tim1_sr);
    put16(report + 50, first_fault.tim1_cr1);
    put16(report + 52, first_fault.tim1_cnt);
    put16(report + 54, first_fault.tim1_ccr1);
    put32(report + 56, first_fault.samples);
}
