#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <stm32u5xx.h>

#include "matrix.h"
#include "physical.h"
#include "scan_map.h"
#include "scan_select.h"
#include "scan_stats.h"
#include "sensor.h"
#include "usb.h"

/*
 * matrix.c against a model of the hardware it drives, in simulated tenths of
 * a microsecond: TIM1 in one-pulse mode pulses TRGO when it reaches its
 * compare value, which starts ADC1's regular sequence if the ADC takes its
 * trigger from there, and each reading's end of conversion raises the ADC
 * interrupt, which the model runs at once, as it would interrupt QMK's main
 * loop. Each sequence reads the sensors of whichever address the GPIOs select,
 * rank by rank into the one data register, and its first rank is logged with
 * how long the address had to settle.
 *
 * A rank does not end while the last reading still waits in the data
 * register, as the board showed: the build that read all four ranks at the
 * end of the sequence stopped at boot with EOC and EOSMP set, no EOS or OVR,
 * and ADSTART still high. That is how the model holds a sequence, not a
 * claim about why the chip does.
 *
 * Faults the board might have, each injected alone: no PLL2, no ADC clock, a
 * sequence that never ends, a sequence that runs on past an unread reading
 * and overruns as RM0456 describes for OVRMOD clear, a TIM1 that never
 * counts, a TRGO that never reaches the ADC and an interrupt that never
 * arrives.
 */

GPIO_TypeDef       fake_gpioa, fake_gpioc;
ADC_TypeDef        fake_adc2;
static ADC_TypeDef adc1;
ADC_Common_TypeDef fake_adc12;
static PWR_TypeDef pwr;
SYSCFG_TypeDef     fake_syscfg;
static RCC_TypeDef rcc;
static DWT_Type    dwt;
TIM_TypeDef        fake_tim1, fake_tim2;
uint32_t           SystemCoreClock = 160000000U;

bool matrix_scan_custom(matrix_row_t current_matrix[]);

/* Handing over to the bootloader resets the chip, so the test unwinds to where it was armed. */
static jmp_buf to_bootloader;
static int     bootloader_jumps;
void bootloader_jump(void) {
    bootloader_jumps++;
    longjmp(to_bootloader, 1);
}
void matrix_init_custom(void);
void ADC1_2_IRQHandler(void);

#define TICKS 10U
#define PERIOD_TICKS (125U * TICKS)

static bool     no_pll2, no_adc_clock, stuck_conversion, runs_on, no_compare, no_trigger, no_irq, gaming;
static int      conversions, bad_conversions, calibrations, interrupts;
static uint32_t preempt_us, isr_ticks;
static sensor_t sensors[6][14];
static double   depth_mm[6][14];

#define LOG_MAX 16384
static struct {
    uint8_t  bank, address;
    uint32_t waited;
    uint64_t at;
    bool     triggered;
} conversion_log[LOG_MAX];
static int      logged;
static uint32_t waited_ticks;

static uint64_t sim_ticks;
static bool     irq_enabled, irq_pending, in_irq;
static uint32_t irq_priority;
static bool     tim1_running;
static uint64_t tim1_fires_at;

static void run_us(uint32_t us);

uint32_t timer_read32(void) { return (uint32_t)(sim_ticks / (1000U * TICKS)); }
uint32_t timer_elapsed32(uint32_t last) { return timer_read32() - last; }

/* The foreground asks for this once per scan it applies, so the interrupt can preempt it there. */
bool wooting_usb_gaming(void) {
    if (preempt_us) run_us(preempt_us);
    return gaming;
}

/* Every read of the cycle counter is a microsecond of CPU later, so each interrupt counts as one. */
DWT_Type *fake_dwt(void) {
    dwt.CYCCNT += 160U;
    return &dwt;
}

/* TIM2 counts microseconds only as a plain up-counter on the internal clock, prescaled to 1 MHz. */
static bool tim2_counts(void) {
    return (fake_tim2.CR1 & (TIM_CR1_CEN | TIM_CR1_DIR | TIM_CR1_CMS | TIM_CR1_OPM | TIM_CR1_UDIS)) == TIM_CR1_CEN &&
           (fake_tim2.SMCR & (TIM_SMCR_SMS | TIM_SMCR_ECE)) == 0 && fake_tim2.PSC == 159 && (fake_tim2.EGR & TIM_EGR_UG) &&
           fake_tim2.ARR == 0xFFFFFFFFU && (rcc.APB1ENR1 & RCC_APB1ENR1_TIM2EN);
}

static int      tim2_reads;
static uint32_t wait_preempt_us;

static void advance(uint64_t ticks) {
    uint64_t before = sim_ticks / TICKS;
    sim_ticks += ticks;
    if (tim2_counts()) fake_tim2.CNT += (uint32_t)(sim_ticks / TICKS - before);
    tim2_reads = 0;
}

/*
 * The scanner reads TIM2 a few times between the model's steps. More reads
 * than that with no time passing are a wait polling it, and each costs a
 * microsecond, the first wait_preempt_us if an interrupt is to hold that wait
 * up. The wait reads its register through a pointer it took once, so the
 * clock and ADC models catch up with the time here. A wait on a TIM2 that
 * does not count would never end, so it fails.
 */
#define TIM2_READS_PER_STEP 16
TIM_TypeDef *fake_tim2_access(void) {
    if (++tim2_reads > TIM2_READS_PER_STEP) {
        if (!tim2_counts()) {
            printf("FAIL: a wait polls TIM2 while it does not count\n");
            exit(1);
        }
        uint32_t us     = wait_preempt_us ? wait_preempt_us : 1U;
        wait_preempt_us = 0;
        advance((uint64_t)us * TICKS);
        fake_rcc();
        fake_adc1();
        tim2_reads = TIM2_READS_PER_STEP;
    }
    return &fake_tim2;
}

void wait_us(uint32_t duration) {
    advance((uint64_t)duration * TICKS);
    waited_ticks += duration * TICKS;
}

void fake_nvic_enable(IRQn_Type irq) { if (irq == ADC1_2_IRQn) irq_enabled = true; }
void fake_nvic_disable(IRQn_Type irq) { if (irq == ADC1_2_IRQn) irq_enabled = false; }
void fake_nvic_set_pending(IRQn_Type irq) { if (irq == ADC1_2_IRQn) irq_pending = true; }
void fake_nvic_clear_pending(IRQn_Type irq) { if (irq == ADC1_2_IRQn) irq_pending = false; }
void fake_nvic_set_priority(IRQn_Type irq, uint32_t priority) { if (irq == ADC1_2_IRQn) irq_priority = priority; }

PWR_TypeDef *fake_pwr(void) { return &pwr; }

static int      tim1_resets, tim2_resets;
/* How long PLL2 takes to lock after it is switched on, and when it was. */
static uint32_t pll2_lock_us;
static uint64_t pll2_on_at = UINT64_MAX;

RCC_TypeDef *fake_rcc(void) {
    if (rcc.APB2RSTR & RCC_APB2RSTR_TIM1RST) {
        memset(&fake_tim1, 0, sizeof fake_tim1);
        fake_tim1.ARR = 0xFFFFU;
        tim1_resets++;
    }
    if (rcc.APB1RSTR1 & RCC_APB1RSTR1_TIM2RST) {
        memset(&fake_tim2, 0, sizeof fake_tim2);
        fake_tim2.ARR = 0xFFFFFFFFU;
        tim2_resets++;
    }
    if (!(rcc.CR & RCC_CR_PLL2ON)) pll2_on_at = UINT64_MAX;
    else if (pll2_on_at == UINT64_MAX) pll2_on_at = sim_ticks;
    if ((rcc.CR & RCC_CR_PLL2ON) && !no_pll2 && sim_ticks - pll2_on_at >= (uint64_t)pll2_lock_us * TICKS) rcc.CR |= RCC_CR_PLL2RDY;
    else rcc.CR &= ~RCC_CR_PLL2RDY;
    return &rcc;
}

/* Stock's ADC clock: PLL2 on HSE, M=2, N=22, P=2, Q=2, R=5, fractional latch on with a zero fraction. */
#define STOCK_PLL2CFGR 0x0004011FU
#define STOCK_PLL2DIVR 0x04010215U

static const uint32_t bank_pins[4] = {1U << 15, 1U << 10, 1U << 11, 1U << 12};

/* Tachyon's electrical state: every bank line driven low. */
static bool all_banks_low(void) {
    uint32_t a = GPIOA->ODR, c = GPIOC->ODR;
    for (int pin = 0; pin < 16; pin++) {
        bool out_a = (bank_pins[0] | 0x33U) & (1U << pin), out_c = (bank_pins[1] | bank_pins[2] | bank_pins[3]) & (1U << pin);
        if ((out_a && ((fake_gpioa.MODER >> (pin * 2)) & 3U) != 1U) || (out_c && ((fake_gpioc.MODER >> (pin * 2)) & 3U) != 1U)) return false;
    }
    return !(a & bank_pins[0]) && !(c & (bank_pins[1] | bank_pins[2] | bank_pins[3]));
}

/* The scanner's TIM1: tenths of a microsecond, one pulse, a trigger out on compare 1, auto-reload 11 past it. */
static bool tim1_ok(void) {
    return fake_tim1.PSC == 15 && (fake_tim1.EGR & TIM_EGR_UG) && (fake_tim1.CR1 & TIM_CR1_OPM) &&
           (fake_tim1.CR2 & TIM_CR2_MMS_Msk) == 3U << TIM_CR2_MMS_Pos &&
           (fake_tim1.CCMR1 & TIM_CCMR1_OC1M_Msk) == 6U << TIM_CCMR1_OC1M_Pos && fake_tim1.ARR == fake_tim1.CCR1 + 11U;
}

/* Stock's regular sequence for banks 0 to 3, channels 1 to 4 in order, as its SQR1 reads under emulation. */
#define SEQUENCE 0x040C2043U
#define CFGR1_TRIGGER (ADC_CFGR1_EXTSEL_Msk | ADC_CFGR1_EXTEN_Msk)
/* Stock's: TIM1_TRGO, external trigger 9, on its rising edge. */
#define TIM1_TRIGGER (9U << ADC_CFGR1_EXTSEL_Pos | ADC_CFGR1_EXTEN_0)

/* The sequence in progress: whether its state was right when it started, and how many of its ranks have ended. */
static bool     sequence_on, sequence_ok, sequence_triggered;
static uint8_t  ranks_done;
static uint32_t sequence_waited;

/*
 * Ends the ranks that can end now. Each puts its reading in the data
 * register and sets EOC and EOSMP; the last sets EOS too, and clears ADSTART
 * if software started the sequence. A rank waits while EOC says the last
 * reading is unread, unless the sequence runs on, when the new reading is
 * lost and OVR set, as OVRMOD clear keeps the old one.
 */
static void end_ranks(void) {
    while (sequence_on && ranks_done < 4) {
        if (adc1.ISR & ADC_ISR_EOC && !runs_on) return;
        uint8_t bank = ranks_done++;
        uint32_t odr = GPIOA->ODR;
        uint8_t address = (uint8_t)((odr & 1U) | ((odr >> 1) & 1U) << 1 | ((odr >> 4) & 1U) << 2 | ((odr >> 5) & 1U) << 3);
        uint8_t row, col;
        uint16_t value = sequence_ok && scan_map_cell(bank, address, true, &row, &col) ? sensor_raw(&sensors[row][col], depth_mm[row][col]) : 2048;
        if (adc1.ISR & ADC_ISR_EOC) adc1.ISR |= ADC_ISR_OVR;
        else adc1.DR = value;
        adc1.ISR |= ADC_ISR_EOC | ADC_ISR_EOSMP;
        if (logged < LOG_MAX) conversion_log[logged++] = (typeof(conversion_log[0])){bank, address, bank ? 0 : sequence_waited, sim_ticks, sequence_triggered};
        conversions++;
        if (ranks_done == 4) {
            adc1.ISR |= ADC_ISR_EOS;
            sequence_on = false;
            if (!sequence_triggered) adc1.CR &= ~ADC_CR_ADSTART;
        }
    }
}

/* Starts one regular sequence: a reading of each bank at the selected address, checked against stock's ADC and GPIO state. */
static void convert(bool triggered, uint32_t waited) {
    uint32_t smp = 0;
    for (int ch = 1; ch <= 4; ch++) smp |= ((adc1.SMPR1 >> (ch * 3)) & 7U) << (ch * 3);
    uint32_t trigger = adc1.CFGR1 & CFGR1_TRIGGER;
    bool     mode    = triggered ? trigger == TIM1_TRIGGER && tim1_ok() && adc1.IER == ADC_IER_EOCIE : trigger == 0;
    uint32_t config  = ADC_CFGR1_RES_Msk | ADC_CFGR1_DMNGT_Msk | ADC_CFGR1_OVRMOD | ADC_CFGR1_CONT | ADC_CFGR1_AUTDLY | ADC_CFGR1_DISCEN;
    sequence_ok = mode && all_banks_low() && adc1.SQR1 == SEQUENCE && (adc1.PCSEL & 0x1EU) == 0x1EU && (adc1.CFGR1 & config) == ADC_CFGR1_RES_0 &&
                  !(adc1.CR & ADC_CR_JADSTART) && adc1.CFGR2 == 0 && smp == 01111U << 3 && (fake_gpioc.MODER & 0xFFU) == 0xFFU &&
                  (fake_adc12.CCR & ADC_CCR_PRESC) == 0 && (rcc.CCIPR3 & RCC_CCIPR3_ADCDACSEL) == (2U << RCC_CCIPR3_ADCDACSEL_Pos) &&
                  (rcc.CR & RCC_CR_PLL2RDY) && rcc.PLL2CFGR == STOCK_PLL2CFGR && rcc.PLL2DIVR == STOCK_PLL2DIVR && rcc.PLL2FRACR == 0 &&
                  (pwr.SVMCR & PWR_SVMCR_ASV) && !(adc1.ISR & (ADC_ISR_EOC | ADC_ISR_EOS | ADC_ISR_OVR));
    if (!sequence_ok) bad_conversions++;
    sequence_on        = true;
    sequence_triggered = triggered;
    sequence_waited    = waited;
    ranks_done         = 0;
    end_ranks();
}

static bool     aden_latched, ready;
static uint32_t isr_model;

/*
 * Status bits the ADC sets in reply to a write. A write to ISR clears the
 * bits it sets, as on the chip, except EOC, which a read of the data register
 * clears. With no hardware trigger, a sequence starts at once and ADSTART
 * clears at its end; with one, ADSTART stays set and each trigger starts a
 * sequence.
 */
ADC_TypeDef *fake_adc1(void) {
    ADC_TypeDef *a = &adc1;
    if (a->ISR != isr_model) a->ISR = isr_model & ~a->ISR;
    if (a->CR & ADC_CR_ADEN) aden_latched = true;
    if (a->CR & ADC_CR_ADDIS) aden_latched = false;
    if (aden_latched) a->CR |= ADC_CR_ADEN;
    if ((a->CR & ADC_CR_ADVREGEN) && !(a->CR & ADC_CR_DEEPPWD)) a->ISR |= ADC_ISR_LDORDY;
    else a->ISR &= ~ADC_ISR_LDORDY;
    bool clocked = !no_adc_clock && (rcc.CR & RCC_CR_PLL2RDY);
    if ((a->CR & ADC_CR_ADCAL) && clocked) {
        if (!(a->CR & ADC_CR_ADEN) && (a->ISR & ADC_ISR_LDORDY) && (a->CR & ADC_CR_ADCALLIN) && (a->PCSEL & 0x1EU) == 0x1EU) calibrations++;
        a->CR &= ~ADC_CR_ADCAL;
    }
    if (a->CR & ADC_CR_ADDIS) {
        a->CR &= ~(ADC_CR_ADDIS | ADC_CR_ADEN);
        a->ISR &= ~ADC_ISR_ADRDY;
        ready = false;
    }
    if (a->CR & ADC_CR_ADSTP) a->CR &= ~(ADC_CR_ADSTP | ADC_CR_ADSTART);
    if (a->CR & ADC_CR_JADSTP) a->CR &= ~(ADC_CR_JADSTP | ADC_CR_JADSTART);
    /* ADRDY sets once as the ADC comes up, and stays clear once written. */
    if ((a->CR & ADC_CR_ADEN) && clocked && !ready) {
        a->ISR |= ADC_ISR_ADRDY;
        ready = true;
    }
    if (!(a->CR & ADC_CR_ADSTART)) sequence_on = false;
    if ((a->CR & ADC_CR_ADSTART) && !sequence_on && !(a->CFGR1 & ADC_CFGR1_EXTEN_Msk) && !stuck_conversion && ready) {
        convert(false, waited_ticks);
        waited_ticks = 0;
    }
    end_ranks();
    isr_model = a->ISR;
    return a;
}

/* A read of the data register takes the reading and clears EOC, which lets a held rank end. */
uint32_t fake_adc1_dr(void) {
    fake_adc1();
    uint32_t value = adc1.DR;
    adc1.ISR &= ~ADC_ISR_EOC;
    isr_model = adc1.ISR;
    fake_adc1();
    return value;
}

/* TIM1's compare: CC1IF and a TRGO pulse, a sequence if the ADC waits for one, its interrupt, and the end of the pulse. */
static void tim1_compare(void) {
    fake_tim1.CR1 &= ~TIM_CR1_CEN;
    fake_tim1.SR |= TIM_SR_CC1IF;
    tim1_running = false;
    fake_adc1();
    if (no_trigger || !aden_latched || !(adc1.CR & ADC_CR_ADSTART) || stuck_conversion || no_adc_clock || sequence_on) return;
    convert(true, fake_tim1.CCR1);
    isr_model = adc1.ISR;
    fake_adc1();
    if ((adc1.IER & ADC_IER_EOCIE) && (adc1.ISR & ADC_ISR_EOC) && !no_irq) irq_pending = true;
}

/* The interrupt takes isr_ticks of CPU, after which TIM1 starts counting. */
static void interrupt(void) {
    irq_pending = false;
    in_irq      = true;
    ADC1_2_IRQHandler();
    interrupts++;
    advance(isr_ticks);
    in_irq = false;
    fake_adc1();
}

static void run_ticks(uint64_t n) {
    uint64_t end = sim_ticks + n;
    for (;;) {
        if ((fake_tim1.CR1 & TIM_CR1_CEN) && !tim1_running && !no_compare) {
            tim1_running  = true;
            tim1_fires_at = sim_ticks + fake_tim1.CCR1;
        }
        if (irq_pending && irq_enabled && !in_irq) {
            interrupt();
            continue;
        }
        uint64_t next = tim1_running && tim1_fires_at < end ? tim1_fires_at : end;
        if (next > sim_ticks) advance(next - sim_ticks);
        if (tim1_running && sim_ticks >= tim1_fires_at) {
            tim1_compare();
            continue;
        }
        if (sim_ticks >= end) break;
    }
}

static void run_us(uint32_t us) { run_ticks((uint64_t)us * TICKS); }

static matrix_row_t m[MATRIX_ROWS];

static void reset_world(void) {
    memset(&fake_gpioa, 0, sizeof fake_gpioa);
    memset(&fake_gpioc, 0, sizeof fake_gpioc);
    memset(&adc1, 0, sizeof adc1);
    memset(&fake_adc12, 0, sizeof fake_adc12);
    memset(&pwr, 0, sizeof pwr);
    memset(&rcc, 0, sizeof rcc);
    memset(&fake_tim1, 0, sizeof fake_tim1);
    memset(&fake_tim2, 0, sizeof fake_tim2);
    adc1.CR      = ADC_CR_DEEPPWD;
    aden_latched = ready = false;
    isr_model    = 0;
    irq_enabled = irq_pending = tim1_running = false;
    memset(m, 0, sizeof m);
    no_pll2 = no_adc_clock = stuck_conversion = runs_on = no_compare = no_trigger = no_irq = gaming = false;
    sequence_on = false;
    preempt_us = isr_ticks = 0;
    pll2_lock_us = wait_preempt_us = 0;
    tim2_reads   = 0;
    pll2_on_at   = UINT64_MAX;
    tim1_resets = tim2_resets = 0;
    calibrations = bad_conversions = conversions = 0;
    logged       = 0;
    waited_ticks = 0;
    for (int r = 0; r < 6; r++)
        for (int c = 0; c < 14; c++) {
            sensors[r][c] = (sensor_t){.rest_field = 150 + rnd() * 300, .bottom_field = 1250, .polarity = rnd() < 0.5 ? -1 : 1, .noise = 3};
            depth_mm[r][c] = 0;
        }
}

/* QMK's main loop, once a millisecond: everything the scan queued, one matrix change per call. */
static int scans(int n) {
    int changes = 0;
    for (int i = 0; i < n; i++) {
        run_us(1000);
        while (matrix_scan_custom(m)) changes++;
    }
    return changes;
}

static int bits(void) {
    int n = 0;
    for (int r = 0; r < MATRIX_ROWS; r++) n += __builtin_popcount(m[r]);
    return n;
}

static bool on(int r, int c) { return m[r] & (1U << c); }

static int keys_in_map(void) {
    int n = 0;
    for (uint8_t b = 0; b < 4; b++)
        for (uint8_t a = 0; a < 16; a++) {
            uint8_t r, c;
            n += scan_map_cell(b, a, true, &r, &c);
        }
    return n;
}

/* Whether the address has a key on a bank. */
static bool key_at(uint8_t bank, uint8_t address) {
    uint8_t r, c;
    return scan_map_cell(bank, address, true, &r, &c);
}

typedef struct {
    uint8_t  version, state;
    uint16_t faults;
    uint32_t now_us, scans, late, waits, busy_us, loops;
    uint16_t longest_scan_us, longest_loop_us;
    uint8_t  stage, start, last_stage, starts;
    uint32_t fault_us, adc_isr, adc_cr;
    uint16_t tim1_sr, tim1_cr1, tim1_cnt, tim1_ccr1;
    uint32_t fault_samples;
} stats_t;

static stats_t stats(void) {
    uint8_t r[WOOTING_SCAN_STATS_SIZE];
    memset(r, 0xA5, sizeof r);
    wooting_scan_stats(r);
#define U16(at) (uint16_t)(r[at] | r[(at) + 1] << 8)
#define U32(at) ((uint32_t)U16(at) | (uint32_t)U16((at) + 2) << 16)
    return (stats_t){r[0],    r[1],    U16(2),  U32(4),  U32(8),  U32(12), U32(16), U32(20), U32(24), U16(28), U16(30),
                     r[32],   r[33],   r[34],   r[35],   U32(36), U32(40), U32(44), U16(48), U16(50), U16(52), U16(54),
                     U32(56)};
}

static void test_select(void) {
    memset(&fake_gpioa, 0, sizeof fake_gpioa);
    memset(&fake_gpioc, 0, sizeof fake_gpioc);
    memset(&adc1, 0, sizeof adc1);
    fake_gpioa.ODR = 0xFFFFU;
    fake_gpioc.ODR = 0xFFFFU;
    scan_select_banks();
    CHECK(!(GPIOA->ODR & bank_pins[0]) && !(GPIOC->ODR & (bank_pins[1] | bank_pins[2] | bank_pins[3])), "all four bank lines low");
    CHECK((GPIOA->ODR & ~bank_pins[0]) == (0xFFFFU & ~bank_pins[0]) && GPIOC->ODR == (0xFFFFU & ~(bank_pins[1] | bank_pins[2] | bank_pins[3])), "nothing else moved");
    CHECK(adc1.PCSEL == 0, "the bank lines leave PCSEL alone");
    scan_select_sequence();
    CHECK(adc1.PCSEL == 0x1EU, "channels 1 to 4 preselected, PCSEL %x", adc1.PCSEL);
    CHECK(adc1.SQR1 == SEQUENCE, "banks 0 to 3 on channels 1 to 4 in one regular sequence, stock's SQR1, got %08x", adc1.SQR1);
    CHECK(!scan_select_address(16), "out of range");
    for (uint8_t a = 0; a < 16; a++) {
        scan_select_address(a);
        uint32_t odr = GPIOA->ODR;
        CHECK((odr & 0x33U) == ((a & 3U) | (a & 0xCU) << 2) && (odr & bank_pins[0]) == 0, "address %u on PA0, PA1, PA4, PA5", a);
    }
}

/* Whatever the bootloader left in TIM1 and TIM2, the scanner starts them from scratch. */
static void test_inherited_timers(void) {
    reset_world();
    fake_tim2 = (TIM_TypeDef){.CR1 = TIM_CR1_CEN | TIM_CR1_DIR, .SMCR = 4U << TIM_SMCR_SMS_Pos, .DIER = TIM_DIER_UIE, .PSC = 3, .ARR = 999, .CNT = 12345};
    fake_tim1 = (TIM_TypeDef){.CR1 = TIM_CR1_CEN, .DIER = TIM_DIER_UIE | TIM_DIER_CC1IE, .BDTR = TIM_BDTR_MOE, .CCER = TIM_CCER_CC1E};
    rcc.APB1ENR1 = RCC_APB1ENR1_TIM2EN;
    matrix_init_custom();
    CHECK(tim2_resets == 1 && tim1_resets == 1, "TIM1 and TIM2 reset once at init, got %d and %d", tim1_resets, tim2_resets);
    CHECK(fake_tim2.CR1 == TIM_CR1_CEN && fake_tim2.SMCR == 0 && fake_tim2.DIER == 0 && tim2_counts(), "TIM2 a plain 1 MHz up-counter");
    CHECK(fake_tim1.DIER == 0 && fake_tim1.BDTR == 0 && fake_tim1.CCER == 0, "TIM1 keeps none of the bootloader's interrupts or outputs");
    uint32_t count = fake_tim2.CNT;
    run_us(1000);
    CHECK(fake_tim2.CNT - count == 1000, "TIM2 counts 1000 in 1 ms, got %u", fake_tim2.CNT - count);
    scans(5);
    CHECK(bits() == 0 && bad_conversions == 0, "scans cleanly after inheriting odd timers");
}

/* Stock's grouped calibration: per address, 100 sequences 1 us apart, after 254 us for the first and 149 us for the rest. */
static void test_boot_calibration_timing(void) {
    reset_world();
    matrix_init_custom();
    CHECK(calibrations == 1, "one linearity calibration at init, got %d", calibrations);
    CHECK(logged == 16 * 100 * 4, "boot takes 100 sequences at each of 16 addresses, got %d readings", logged);
    int bad = 0;
    for (int at = 0; at < logged; at++) {
        int      address = at / 400, sample = at / 4 % 100, bank = at % 4;
        uint32_t want    = bank ? 0 : sample ? 1 : address ? 149 : 254;
        typeof(conversion_log[0]) *c = &conversion_log[at];
        if (c->triggered || c->bank != bank || c->address != address || c->waited != want * TICKS) bad++;
    }
    CHECK(bad == 0, "%d boot readings out of stock's order or timing", bad);
    CHECK(bad_conversions == 0, "%d boot sequences with bad ADC/GPIO state", bad_conversions);
    CHECK(irq_enabled && irq_priority == 1, "scan interrupt on at priority 1 once boot calibration is done");
}

/*
 * Checks the first whole scan in the log against stock's grouped order and
 * settle times: each address's banks in one sequence, 2 us after selecting
 * the address, or 6 us if the key read last on one of its banks was past
 * rest. The first sequence of the scan also waits for its 125 us slot.
 */
static void check_scan(const char *what, int active_bank, int active_address) {
    int first = 0;
    while (first < logged && !(conversion_log[first].bank == 0 && conversion_log[first].address == 0)) first++;
    CHECK(first + 64 < logged, "%s: a whole scan and the start of the next logged", what);
    if (first + 64 >= logged) return;
    uint32_t total   = 0;
    int      bad     = 0;
    bool     pending = active_bank >= 0 && active_address == 15;
    for (int k = 0; k < 64; k++) {
        uint8_t  bank = (uint8_t)(k % 4), address = (uint8_t)(k / 4);
        uint32_t want = bank ? 0 : (pending && key_at((uint8_t)active_bank, address) ? 6 : 2) * TICKS;
        if (bank == 0 && pending && key_at((uint8_t)active_bank, address)) pending = false;
        if (bank == 3 && address == active_address) pending = true;
        typeof(conversion_log[0]) *c = &conversion_log[first + k];
        bool ok = c->triggered && c->bank == bank && c->address == address && (k == 0 ? c->waited >= want : c->waited == want);
        if (!ok) {
            bad++;
            printf("  %s: reading %d (bank %d address %d) waited %u ticks, stock waits %u\n", what, k, c->bank, c->address, c->waited, want);
        }
        if (k > 0) total += c->waited;
    }
    /* TIM2 counts whole microseconds, so a start can land up to 0.9 us off its slot. */
    uint64_t period = conversion_log[first + 64].at - conversion_log[first].at;
    CHECK(bad == 0, "%s: %d readings out of stock's order or timing", what, bad);
    CHECK(period > PERIOD_TICKS - TICKS && period < PERIOD_TICKS + TICKS, "%s: scans %.1f us apart", what, period / (double)TICKS);
    printf("matrix: %s, TIM1 waits %.1f us within a scan, scans start %.1f us apart\n", what, total / (double)TICKS, period / (double)TICKS);
}

static void test_scan_timing(void) {
    scans(200);
    CHECK(bits() == 0 && bad_conversions == 0, "rest reads no keys, %d bad conversions", bad_conversions);
    logged = 0;
    scans(1);
    check_scan("at rest", -1, -1);
    uint8_t r, c;
    scan_map_cell(1, 5, true, &r, &c);
    depth_mm[r][c] = 1.5;
    scans(1);
    logged = 0;
    scans(1);
    check_scan("one key pressed", 1, 5);
    depth_mm[r][c] = 0;
    scan_map_cell(2, 15, true, &r, &c);
    depth_mm[r][c] = 1.5;
    scans(1);
    logged = 0;
    scans(1);
    check_scan("last address pressed", 2, 15);
    depth_mm[r][c] = 0;
    scans(20);
    CHECK(bad_conversions == 0, "%d triggered conversions with bad ADC/GPIO/TIM1 state", bad_conversions);
}

static void test_every_key(void) {
    int n = keys_in_map();
    for (int k = 0; k < 64; k++) {
        uint8_t r, c;
        if (!scan_map_cell((uint8_t)(k % 4), (uint8_t)(k / 4), true, &r, &c)) continue;
        depth_mm[r][c] = 1.5;
        scans(1);
        CHECK(bits() == 1 && on(r, c), "pressing (%d,%d) reads only (%d,%d)", r, c, r, c);
        depth_mm[r][c] = 0;
        scans(1);
        CHECK(bits() == 0, "releasing (%d,%d)", r, c);
    }
    CHECK(n == 63, "63 keys in the split space bar map, got %d", n);
    CHECK(bad_conversions == 0, "%d bad conversions", bad_conversions);
    printf("matrix: 63 keys individually, %d conversions checked\n", conversions);
}

static void test_a_and_d_are_independent_unless_gaming(void) {
    depth_mm[3][1] = 1.0;
    depth_mm[3][3] = 2.0;
    scans(1);
    CHECK(on(3, 1) && on(3, 3) && bits() == 2, "gaming off: A and D both register");
    depth_mm[3][1] = depth_mm[3][3] = 0;
    scans(1);
}

static void test_rappy_snappy(void) {
    gaming         = true;
    depth_mm[3][1] = 1.0;
    scans(1);
    CHECK(on(3, 1) && !on(3, 3), "A alone");
    depth_mm[3][3] = 2.0;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "D deeper takes over from A");
    depth_mm[3][1] = 3.0;
    scans(1);
    CHECK(on(3, 1) && !on(3, 3), "A deeper takes back");
    depth_mm[3][1] = 0;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "A released hands back to D");
    depth_mm[3][3] = 0;
    depth_mm[3][2] = 2.0;
    depth_mm[3][4] = 2.0;
    scans(1);
    CHECK(on(3, 2) && on(3, 4) && bits() == 2, "S and F are not snappy");
    depth_mm[3][2] = depth_mm[3][4] = 0;
    depth_mm[3][1] = 1.0;
    depth_mm[3][3] = 2.0;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "D holds while both are down");
    gaming = false;
    scans(1);
    CHECK(on(3, 1) && on(3, 3), "turning gaming off while both are held shows both");
    gaming = true;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "turning it back on with no new scan queued holds A back again");
    gaming         = false;
    depth_mm[3][1] = depth_mm[3][3] = 0;
    scans(1);
}

/* The keys that went down since the last call, as A, D and everything else. */
static int presses(int *a, int *d) {
    matrix_row_t p[MATRIX_ROWS] = {0};
    wooting_physical_presses(p);
    *a = p[3] >> 1 & 1;
    *d = p[3] >> 3 & 1;
    int n = 0;
    for (int r = 0; r < MATRIX_ROWS; r++) n += __builtin_popcount(p[r]);
    return n;
}

/* Stock lights trails and wakes from the switches, before Rappy Snappy picks one. */
static void test_physical_keys_before_rappy_snappy(void) {
    int a, d;
    gaming = true;
    presses(&a, &d);
    depth_mm[3][1] = 1.0;
    scans(1);
    CHECK(on(3, 1) && presses(&a, &d) == 1 && a, "A alone is a press");
    depth_mm[3][3] = 2.0;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "D deeper takes over");
    CHECK(presses(&a, &d) == 1 && d, "D going down is a press, A losing is no release");
    depth_mm[3][1] = 3.0;
    scans(1);
    CHECK(on(3, 1) && !on(3, 3), "A deeper takes back");
    CHECK(presses(&a, &d) == 0, "A taking over is no new press");
    depth_mm[3][1] = 0;
    scans(1);
    CHECK(!on(3, 1) && on(3, 3), "A released hands back to D");
    CHECK(presses(&a, &d) == 0 && wooting_physical_down(), "D coming back is no new press");
    depth_mm[3][3] = 0;
    scans(1);
    CHECK(bits() == 0 && !wooting_physical_down() && presses(&a, &d) == 0, "both released");

    /* A tapped while D wins and QMK's loop stalls: no matrix change, but a press. */
    depth_mm[3][3] = 3.0;
    scans(1);
    presses(&a, &d);
    run_us(200);
    depth_mm[3][1] = 1.0;
    run_us(700);
    depth_mm[3][1] = 0;
    run_us(20000);
    int changes = scans(3);
    CHECK(changes == 0 && on(3, 3) && !on(3, 1), "the held back tap never reaches the matrix");
    CHECK(presses(&a, &d) == 1 && a, "it is still a press after the stalled scans drain");
    depth_mm[3][3] = 0;
    scans(1);
    gaming = false;
    presses(&a, &d);
}

/* Scans that change nothing take no room, so a stalled loop with keys held never stops the scan. */
static void test_unchanged_scans_take_no_room(void) {
    depth_mm[2][2] = 2.0;
    depth_mm[3][5] = 3.0;
    scans(2);
    stats_t before = stats();
    int     count  = conversions;
    run_us(50000);
    stats_t after = stats();
    CHECK(conversions - count == 400 * 64 && after.scans - before.scans == 400 && after.waits == before.waits,
          "50 ms of stall with two keys held: %d conversions, %u waits", conversions - count, after.waits - before.waits);
    CHECK(!matrix_scan_custom(m) && on(2, 2) && on(3, 5) && bits() == 2, "nothing new to apply after the stall");
    depth_mm[2][2] = depth_mm[3][5] = 0;
    scans(2);
}

/* With QMK's loop stalled through 16 changes, the queue fills and the scan waits instead of dropping one. */
static void test_queue_full_waits(void) {
    uint8_t r, c;
    scan_map_cell(0, 13, true, &r, &c);
    stats_t before = stats();
    for (int i = 0; i < 40; i++) {
        depth_mm[r][c] = i % 2 ? 0 : 1.5;
        run_us(500);
    }
    depth_mm[r][c] = 0;
    run_us(20000);
    int     count = conversions;
    stats_t full  = stats();
    run_us(20000);
    CHECK(conversions == count && !tim1_running && full.waits == before.waits + 1 && full.state == 2, "scan waits once 16 changes are queued");
    int changes = matrix_scan_custom(m);
    CHECK(changes == 1 && on(r, c), "QMK takes the first press");
    run_us(1000);
    CHECK(conversions > count && stats().state == 1, "scan resumes once QMK takes a scan");
    while (matrix_scan_custom(m)) changes++;
    changes += scans(5);
    CHECK(bits() == 0 && bad_conversions == 0, "queue drains cleanly");
    CHECK(changes >= 16, "every queued change reaches QMK, %d", changes);
}

/* A press shorter than one QMK loop, while the loop is stalled, still reaches QMK as a press and a release. */
static void test_short_press_survives_a_stall(void) {
    uint8_t r, c;
    scan_map_cell(0, 13, true, &r, &c);
    run_us(200);
    depth_mm[r][c] = 1.5;
    run_us(700);
    depth_mm[r][c] = 0;
    run_us(20000);
    bool pressed = matrix_scan_custom(m) && on(r, c) && bits() == 1;
    int  changes = scans(3);
    CHECK(pressed && changes == 1 && bits() == 0, "short press during a stall reaches QMK as one press and one release");
}

/* The scan interrupt lands while matrix_scan works through the queue. */
static void test_interrupt_during_matrix_scan(void) {
    preempt_us = 400;
    int changes = 0;
    depth_mm[2][2] = 2.0;
    for (int i = 0; i < 20; i++) changes += scans(1);
    CHECK(on(2, 2) && bits() == 1, "W held reads pressed with the scan preempting matrix_scan");
    depth_mm[2][2] = 0;
    for (int i = 0; i < 20; i++) changes += scans(1);
    CHECK(bits() == 0 && changes == 2, "W released, exactly two matrix changes, got %d", changes);
    CHECK(bad_conversions == 0, "%d bad conversions", bad_conversions);
    preempt_us = 0;
}

/* The report counts what the scan did: every scan on its slot, each interrupt, each pass of QMK's loop. */
static void test_stats(void) {
    reset_world();
    matrix_init_custom();
    scans(2);
    stats_t a     = stats();
    int     irqs  = interrupts;
    uint32_t calls = a.loops;
    scans(100);
    stats_t b = stats();
    CHECK(b.version == 2 && b.state == 1 && b.stage == 0 && b.starts == 1, "version %u, state %u, fault stage %u, %u starts", b.version, b.state, b.stage, b.starts);
    CHECK(b.now_us == fake_tim2.CNT, "time is TIM2's");
    CHECK(b.scans - a.scans == 800 && b.late == a.late && b.waits == a.waits, "100 ms: %u scans, %u late", b.scans - a.scans, b.late - a.late);
    CHECK(b.busy_us - a.busy_us == (uint32_t)(interrupts - irqs), "one modelled us of interrupt each, %u for %d", b.busy_us - a.busy_us, interrupts - irqs);
    CHECK(b.loops - calls == 100 && b.longest_scan_us == 125 && b.longest_loop_us >= 1000 && b.longest_loop_us < 1100, "loops %u, longest scan %u us, longest loop %u us",
          b.loops - calls, b.longest_scan_us, b.longest_loop_us);

    /* An interrupt that takes 6 us per address makes every scan late, and the scans run back to back. */
    isr_ticks = 6 * TICKS;
    scans(10);
    stats_t slow = stats();
    isr_ticks    = 0;
    scans(10);
    stats_t back = stats();
    CHECK(slow.late - b.late > 50 && slow.longest_scan_us > 125 && back.late - slow.late <= 1, "slow interrupt: %u late scans, longest %u us",
          slow.late - b.late, slow.longest_scan_us);
    CHECK(bits() == 0 && bad_conversions == 0, "still reads cleanly");
    printf("matrix: a 6 us interrupt per address stretches a scan to %u us\n", slow.longest_scan_us);
}

static void test_conversion_fault(void) {
    depth_mm[2][2] = 2.0;
    scans(2);
    CHECK(on(2, 2), "W pressed before fault");
    uint32_t count  = fake_tim2.CNT;
    uint64_t at     = sim_ticks;
    int      resets = tim2_resets;
    uint16_t before = stats().faults;
    stuck_conversion = true;
    int changed      = scans(10);
    CHECK(changed == 1 && bits() == 0, "a conversion that never ends releases everything within 10 ms");
    CHECK(!wooting_physical_down(), "and every switch reads as up");
    CHECK(stats().faults == before + 1 && stats().state == 3, "one fault reported");
    CHECK(stats().stage == 9 && stats().start == 1 && stats().fault_samples > 0, "named as a TIM1 compare that ended no sequence, stage %u", stats().stage);
    conversions = 0;
    scans(1500);
    CHECK(conversions == 0 && bits() == 0, "no scanning while faulted before the retry");
    stuck_conversion = false;
    scans(600);
    CHECK(conversions > 0, "retried after 2 s");
    scans(40);
    CHECK(on(2, 2) && bits() == 1, "W reads pressed again");
    CHECK(tim2_resets == resets && fake_tim2.CNT - count == (uint32_t)((sim_ticks - at) / TICKS), "TIM2 runs on unbroken across the retry");
    depth_mm[2][2] = 0;
    scans(2);
}

/* A fault at boot that clears before the first retry costs 2 s. One that stays hands over to the bootloader. */
/* Each fault the board might have, alone, and the first-fault stage the report names it by, as scan_stats.h numbers them. */
static const struct {
    bool       *fault;
    const char *name;
    uint8_t     stage;
    bool        scans_at_boot;
} board_faults[] = {
    {&no_pll2, "PLL2 never locks", 2, false},
    {&no_adc_clock, "no ADC clock", 4, false},
    {&stuck_conversion, "a sequence that never ends", 6, false},
    {&runs_on, "a sequence that runs on past an unread reading", 7, false},
    {&no_compare, "TIM1 never counts", 8, true},
    {&no_trigger, "TRGO never reaches the ADC", 9, true},
    {&no_irq, "the scan interrupt never arrives", 10, true},
};
#define BOARD_FAULTS (int)(sizeof board_faults / sizeof board_faults[0])

/* Registers that tell one stage from another, as the report keeps them. */
static void check_fault_registers(const char *name, stats_t s) {
    switch (s.stage) {
        case 8:
            CHECK((s.tim1_cr1 & TIM_CR1_CEN) && !(s.tim1_sr & TIM_SR_CC1IF) && (s.adc_cr & ADC_CR_ADSTART), "%s: TIM1 on, never compared, ADC armed", name);
            break;
        case 9:
            CHECK((s.tim1_sr & TIM_SR_CC1IF) && (s.adc_cr & ADC_CR_ADSTART) && !(s.adc_isr & ADC_ISR_EOS), "%s: TIM1 compared, ADC armed, no sequence end", name);
            break;
        case 10:
            CHECK((s.tim1_sr & TIM_SR_CC1IF) && (s.adc_isr & ADC_ISR_EOC), "%s: TIM1 compared, a reading waiting", name);
            break;
        case 7:
        case 11:
            CHECK(s.adc_isr & ADC_ISR_OVR, "%s: ISR shows the overrun", name);
            break;
    }
    CHECK(s.fault_samples == 0, "%s: no sequence taken before the fault, got %u", name, s.fault_samples);
}

/* A fault at boot that clears before the first retry costs 2 s. One that stays hands over to the bootloader, after the report has named it. */
static void test_init_faults(void) {
    for (int i = 0; i < BOARD_FAULTS; i++) {
        const char *name = board_faults[i].name;
        reset_world();
        *board_faults[i].fault = true;
        matrix_init_custom();
        conversions = 0;
        scans(1900);
        stats_t s = stats();
        CHECK(bits() == 0 && (board_faults[i].scans_at_boot || conversions == 0) && s.scans == 0, "%s: nothing reads", name);
        CHECK(s.stage == board_faults[i].stage && s.start == 1 && s.last_stage == s.stage && s.state == (board_faults[i].scans_at_boot ? 3 : 0),
              "%s: stage %u (want %u) on start %u, state %u", name, s.stage, board_faults[i].stage, s.start, s.state);
        check_fault_registers(name, s);
        *board_faults[i].fault = false;
        scans(200);
        CHECK(bits() == 0 && irq_enabled && stats().scans > 0, "%s: recovered at rest", name);
        CHECK(stats().stage == board_faults[i].stage && stats().last_stage == board_faults[i].stage && stats().starts == 2, "%s: the first fault stays in the report", name);
        depth_mm[1][1] = 2.0;
        scans(2);
        CHECK(on(1, 1) && bits() == 1, "%s: Esc works after the fault clears", name);
    }

    for (int i = 0; i < BOARD_FAULTS; i++) {
        const char *name = board_faults[i].name;
        reset_world();
        *board_faults[i].fault = true;
        bootloader_jumps       = 0;
        uint32_t     booted    = timer_read32();
        volatile int ms        = 0;
        stats_t      before    = {0};
        if (!setjmp(to_bootloader)) {
            matrix_init_custom();
            for (; ms < 10000; ms = (int)timer_elapsed32(booted)) {
                scans(1);
                if (before.version == 0 && timer_elapsed32(booted) >= 5900) before = stats();
            }
        }
        ms = (int)timer_elapsed32(booted);
        CHECK(bootloader_jumps == 1 && ms >= 5990 && ms <= 6050, "%s: bootloader after three failed starts, at %d ms", name, ms);
        CHECK(before.stage == board_faults[i].stage && before.start == 1 && before.starts == 3 && before.scans == 0,
              "%s: 100 ms before the handover the report names stage %u from start %u of %u", name, before.stage, before.start, before.starts);
        *board_faults[i].fault = false;
    }
    reset_world();
    matrix_init_custom();
}

/* A sequence that outruns the interrupt while scanning, as one held up by USB might, is an overrun fault, not readings out of bank order. */
static void test_scan_overrun(void) {
    reset_world();
    matrix_init_custom();
    scans(10);
    runs_on = true;
    scans(10);
    stats_t s = stats();
    CHECK(s.stage == 11 && s.state == 3 && s.faults == 1 && bits() == 0, "overrun while scanning: stage %u, state %u", s.stage, s.state);
    CHECK(s.adc_isr & ADC_ISR_OVR, "overrun in the ISR kept");
    runs_on = false;
    scans(2100);
    CHECK(stats().state == 1 && bad_conversions == 0, "scans again after the retry, %d bad conversions", bad_conversions);
    depth_mm[1][1] = 2.0;
    scans(2);
    CHECK(on(1, 1) && bits() == 1, "Esc works after the overrun");
    depth_mm[1][1] = 0;
    scans(2);
}

/*
 * The board's first fault on the build that read a sequence at its end:
 * stage 6 on start 1, ADC1 ISR 0x1006 (LDORDY, EOC, EOSMP) and CR 0x10010005
 * (ADVREGEN, ADCALLIN, ADSTART, ADEN). A reader that waits for EOS with the
 * first rank's reading unread leaves the model the same way, and taking the
 * readings one by one lets the sequence end.
 */
static void test_unread_reading_holds_the_sequence(void) {
    reset_world();
    RCC->CR = RCC_CR_PLL2ON;
    (void)RCC->CR;
    ADC1->CR   = ADC_CR_ADVREGEN;
    ADC1->CR   = ADC_CR_ADVREGEN | ADC_CR_ADCALLIN | ADC_CR_ADCAL;
    ADC1->SQR1 = SEQUENCE;
    ADC1->CR   = ADC_CR_ADVREGEN | ADC_CR_ADCALLIN | ADC_CR_ADEN;
    ADC1->ISR  = ADC_ISR_ADRDY;
    ADC1->CR   = ADC_CR_ADVREGEN | ADC_CR_ADCALLIN | ADC_CR_ADEN | ADC_CR_ADSTART;
    for (int poll = 0; poll < 1000; poll++) (void)ADC1->ISR;
    CHECK(ADC1->ISR == 0x1006U && ADC1->CR == 0x10010005U, "the board's registers with the first reading unread: ISR %08x CR %08x", ADC1->ISR, ADC1->CR);
    for (int bank = 0; bank < 4; bank++) {
        CHECK(ADC1->ISR & ADC_ISR_EOC, "rank %d ended", bank + 1);
        (void)fake_adc1_dr();
    }
    CHECK((ADC1->ISR & (ADC_ISR_EOS | ADC_ISR_OVR | ADC_ISR_EOC)) == ADC_ISR_EOS && !(ADC1->CR & ADC_CR_ADSTART), "taken one by one, the sequence ends without an overrun");
}

/* On an ADC that holds a rank behind an unread reading, as the board did, the scanner boots, calibrates and scans. */
static void test_boots_where_the_board_stopped(void) {
    reset_world();
    matrix_init_custom();
    stats_t s = stats();
    CHECK(s.stage == 0 && s.starts == 1, "boot calibration finishes: first fault stage %u, ISR %08x, CR %08x", s.stage, s.adc_isr, s.adc_cr);
    scans(10);
    s = stats();
    CHECK(s.state == 1 && s.scans == 80 && s.stage == 0 && bad_conversions == 0, "scanning: state %u, %u scans, stage %u", s.state, s.scans, s.stage);
    depth_mm[1][1] = 2.0;
    scans(2);
    CHECK(on(1, 1) && bits() == 1, "Esc reads pressed");
    depth_mm[1][1] = 0;
    scans(2);
}

/*
 * The ADC and PLL2 waits time out by TIM2, from the first boot on, across its
 * wrap, and a wait an interrupt holds up past its timeout still sees a bit
 * that set meanwhile.
 */
static void test_waits_by_tim2(void) {
    reset_world();
    pll2_lock_us = 300;
    uint64_t at  = sim_ticks;
    matrix_init_custom();
    stats_t s = stats();
    CHECK(s.stage == 0 && s.starts == 1 && sim_ticks - at >= 300 * TICKS, "PLL2 locking 300 us late at boot is waited for: stage %u", s.stage);
    scans(2);
    CHECK(stats().scans > 0 && bad_conversions == 0, "and the scan runs");

    reset_world();
    pll2_lock_us = 2500;
    at           = sim_ticks;
    matrix_init_custom();
    s = stats();
    CHECK(s.stage == 2 && sim_ticks - at >= 2000 * TICKS && sim_ticks - at < 2100 * TICKS, "PLL2 2500 us late times out after 2 ms: stage %u after %.1f us", s.stage,
          (sim_ticks - at) / (double)TICKS);

    reset_world();
    pll2_lock_us    = 2500;
    wait_preempt_us = 2500;
    matrix_init_custom();
    s = stats();
    CHECK(s.stage == 0 && s.starts == 1 && wait_preempt_us == 0, "a wait held up past its timeout while PLL2 locked is no fault: stage %u", s.stage);

    reset_world();
    no_pll2 = true;
    matrix_init_custom();
    uint64_t spent = 0;
    for (int ms = 0; ms < 3000 && stats().starts < 2; ms++) {
        run_us(1000);
        fake_tim2.CNT = 0xFFFFFFFFU - 999U;
        at            = sim_ticks;
        matrix_scan_custom(m);
        spent = sim_ticks - at;
    }
    s = stats();
    CHECK(s.starts == 2 && s.last_stage == 2 && fake_tim2.CNT < 2100 && spent >= 2000 * TICKS && spent < 2100 * TICKS,
          "a retry's PLL2 wait across TIM2's wrap still lasts 2 ms: %u starts, %.1f us", s.starts, spent / (double)TICKS);
}

static void test_held_at_boot(void) {
    reset_world();
    depth_mm[5][4] = 3.5;
    matrix_init_custom();
    scans(100);
    CHECK(bits() == 0, "held at boot reads released");
    depth_mm[5][4] = 0;
    conversions = 0;
    scans(30000);
    printf("matrix: %d readings in 30 s, %.0f scans a second\n", conversions, conversions / 64.0 / 30);
    CHECK(conversions > 30 * 7990 * 64 && irq_enabled, "scanning ran throughout");
    depth_mm[5][4] = 1.0;
    scans(1);
    CHECK(on(5, 4) && bits() == 1, "split space left works 30 s after release, once it has relearnt its rest");
}

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    test_select();
    test_unread_reading_holds_the_sequence();
    test_boots_where_the_board_stopped();
    test_inherited_timers();
    test_stats();
    test_boot_calibration_timing();
    test_scan_timing();
    test_every_key();
    test_a_and_d_are_independent_unless_gaming();
    test_rappy_snappy();
    test_physical_keys_before_rappy_snappy();
    test_unchanged_scans_take_no_room();
    test_queue_full_waits();
    test_short_press_survives_a_stall();
    test_interrupt_during_matrix_scan();
    test_conversion_fault();
    test_init_faults();
    test_scan_overrun();
    test_waits_by_tim2();
    test_held_at_boot();
    printf(failures ? "matrix: %d FAILED\n" : "matrix: all passed\n", failures);
    return failures != 0;
}
