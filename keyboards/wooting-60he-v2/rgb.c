#include <stm32u5xx.h>
#include <string.h>

#include "rgb.h"
#include "rgb_matrix.h"
#include "timer.h"
#include "util.h"

/*
 * RGB Matrix driver for the per-key LEDs of the Wooting 60HE v2, as the stock
 * 2.14.2 application drives them: one IS31FL3741 at 7-bit address 0x30 on
 * I2C1, SCL on PB8 and SDA on PB9 (AF4, open drain, no internal pull-up),
 * hardware shutdown (SDB) on PB7, and a TIMINGR of 0x00F07BFF on the 160 MHz
 * PCLK1, about 400 kHz.
 *
 * A frame is about 5 ms on the bus, too long to block the Hall scan, so
 * flush() only starts it and the I2C1 interrupt sends the rest. A frame still
 * going when the LEDs change again is followed by another, so the last
 * colours always reach the chip without another flush().
 *
 * If the chip NACKs, the bus errors or a transfer stalls, the chip is held in
 * hardware shutdown, so dark, and flush() sets it up again every RETRY_MS.
 */

#define ADDRESS (0x30U << 1)

#define RETRY_MS 2000U
#define WRITE_TIMEOUT_MS 2U
#define FRAME_TIMEOUT_MS 50U

#define SDB_PIN 7U
#define SCL_PIN 8U
#define SDA_PIN 9U
#define I2C1_AF 4U

#define TIMING 0x00F07BFFU

#define REG_UNLOCK 0xFE
#define REG_PAGE 0xFD
#define UNLOCK 0xC5

#define PAGE_PWM_0 0
#define PAGE_PWM_1 1
#define PAGE_SCALING_0 2
#define PAGE_SCALING_1 3
#define PAGE_FUNCTION 4

#define SCALING_0_COUNT 180
#define SCALING_1_COUNT 171

#define REG_CONFIGURATION 0x00
#define REG_GLOBAL_CURRENT 0x01
#define REG_PULL 0x02
#define REG_RESET 0x3F
#define RESET 0xAE

/* The stock values: normal operation with SWS 0011, full global current, and 0x35 for the SW and CS resistors. */
#define CONFIGURATION 0x31
#define GLOBAL_CURRENT 0xFF
#define PULL 0x35

/*
 * Each key's LED is three adjacent CS lines on one SW line: red, green, blue.
 * Stock numbers them so that LED n < 90 is SW n/10+1, CS 3(n%10)+1, which is
 * PWM page 0 register 3n, and LED n >= 90 is SW (n-90)/3+1,
 * CS 31+3((n-90)%3), which is page 1 register 0x5A + 3(n-90). Only page 0
 * registers 0 to 149 and page 1 registers 0x5A to 0x8F carry LEDs.
 */
#define PWM_0_COUNT 150
#define PWM_1_FIRST 0x5A
#define PWM_1_COUNT 54

static uint8_t pwm[PWM_0_COUNT + PWM_1_COUNT];

/* Stock's LED number for each key, in the order of rgb_matrix.layout, from its split space ANSI table. */
static const uint8_t leds[] = {
    0,  1,  2,  3,  4,  5,  6,  7,  8,  9,  90, 91, 92, 107,
    10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 93, 94, 95, 98,
    20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 96, 97, 104,
    30, 32, 33, 34, 35, 36, 37, 38, 39, 99, 100, 101,
    40, 41, 42, 43, 45, 47, 48, 49, 102, 103,
};

_Static_assert(ARRAY_SIZE(leds) == RGB_MATRIX_LED_COUNT, "every LED in rgb_matrix.layout has a stock LED number");

static const uint8_t unlock     = UNLOCK;
static const uint8_t page_pwm_0 = PAGE_PWM_0;
static const uint8_t page_pwm_1 = PAGE_PWM_1;

static const struct {
    uint8_t        reg;
    const uint8_t *data;
    uint8_t        length;
} frame[] = {
    {REG_UNLOCK, &unlock, 1},
    {REG_PAGE, &page_pwm_0, 1},
    {0, pwm, PWM_0_COUNT},
    {REG_UNLOCK, &unlock, 1},
    {REG_PAGE, &page_pwm_1, 1},
    {PWM_1_FIRST, pwm + PWM_0_COUNT, PWM_1_COUNT},
};

#define IRQS (I2C_CR1_TXIE | I2C_CR1_STOPIE | I2C_CR1_NACKIE | I2C_CR1_ERRIE)
#define ERRORS (I2C_ISR_NACKF | I2C_ISR_BERR | I2C_ISR_ARLO | I2C_ISR_OVR)

static volatile bool    ok;
static volatile bool    busy;
static volatile bool    dirty;
static volatile uint8_t segment;
static volatile uint8_t position;
static volatile uint32_t frame_start;
static uint32_t          last_attempt;

static void pin_mode(uint32_t pin, uint32_t mode) {
    GPIOB->MODER = (GPIOB->MODER & ~(3UL << (pin * 2))) | (mode << (pin * 2));
}

static void pins_init(void) {
    RCC->AHB2ENR1 |= RCC_AHB2ENR1_GPIOBEN;
    (void)RCC->AHB2ENR1;

    GPIOB->BSRR = 1UL << (SDB_PIN + 16);
    GPIOB->OTYPER &= ~(1UL << SDB_PIN);
    GPIOB->OSPEEDR = (GPIOB->OSPEEDR & ~(3UL << (SDB_PIN * 2))) | (2UL << (SDB_PIN * 2));
    GPIOB->PUPDR &= ~(3UL << (SDB_PIN * 2));
    pin_mode(SDB_PIN, 1);

    for (uint32_t pin = SCL_PIN; pin <= SDA_PIN; pin++) {
        GPIOB->OTYPER |= 1UL << pin;
        GPIOB->OSPEEDR |= 3UL << (pin * 2);
        GPIOB->PUPDR &= ~(3UL << (pin * 2));
        GPIOB->AFR[1] = (GPIOB->AFR[1] & ~(0xFUL << ((pin - 8) * 4))) | (I2C1_AF << ((pin - 8) * 4));
        pin_mode(pin, 2);
    }
}

static void i2c_reset(void) {
    I2C1->CR1 = 0;
    /* PE has to stay clear for three APB clocks. */
    (void)I2C1->CR1;
    (void)I2C1->CR1;
    (void)I2C1->CR1;
    I2C1->ICR = I2C_ICR_STOPCF | I2C_ICR_NACKCF | I2C_ICR_BERRCF | I2C_ICR_ARLOCF | I2C_ICR_OVRCF;
    I2C1->CR1 = I2C_CR1_PE;
}

static void fail(void) {
    GPIOB->BSRR = 1UL << (SDB_PIN + 16);
    i2c_reset();
    busy         = false;
    ok           = false;
    last_attempt = timer_read32();
}

static void start_transfer(uint8_t length) {
    I2C1->CR2 = ADDRESS | ((uint32_t)(length + 1U) << I2C_CR2_NBYTES_Pos) | I2C_CR2_AUTOEND | I2C_CR2_START;
}

static bool write(uint8_t reg, const uint8_t *data, uint8_t length) {
    uint32_t start = timer_read32();
    uint16_t sent  = 0;
    start_transfer(length);
    for (;;) {
        uint32_t isr = I2C1->ISR;
        if (isr & ERRORS) {
            return false;
        }
        if (isr & I2C_ISR_STOPF) {
            I2C1->ICR = I2C_ICR_STOPCF;
            return sent == length + 1U;
        }
        if (isr & I2C_ISR_TXIS) {
            I2C1->TXDR = sent == 0 ? reg : data[sent - 1];
            sent++;
        }
        if (timer_elapsed32(start) > WRITE_TIMEOUT_MS) {
            return false;
        }
    }
}

static bool write_byte(uint8_t reg, uint8_t value) {
    return write(reg, &value, 1);
}

static bool select_page(uint8_t page) {
    return write_byte(REG_UNLOCK, UNLOCK) && write_byte(REG_PAGE, page);
}

static bool chip_init(void) {
    /* The function page works with SDB low. Clear old PWM values before releasing shutdown. */
    if (!select_page(PAGE_FUNCTION) || !write_byte(REG_RESET, RESET)) {
        return false;
    }
    GPIOB->BSRR = 1UL << SDB_PIN;
    if (!select_page(PAGE_SCALING_0)) {
        return false;
    }
    for (uint8_t reg = 0; reg < SCALING_0_COUNT; reg++) {
        if (!write_byte(reg, 0xFF)) {
            return false;
        }
    }
    if (!select_page(PAGE_SCALING_1)) {
        return false;
    }
    for (uint8_t reg = 0; reg < SCALING_1_COUNT; reg++) {
        if (!write_byte(reg, 0xFF)) {
            return false;
        }
    }
    return select_page(PAGE_FUNCTION) && write_byte(REG_GLOBAL_CURRENT, GLOBAL_CURRENT) && write_byte(REG_PULL, PULL) && write_byte(REG_CONFIGURATION, CONFIGURATION);
}

static void setup(void) {
    i2c_reset();
    if (chip_init()) {
        ok    = true;
        dirty = true;
    } else {
        fail();
    }
    last_attempt = timer_read32();
}

static void start_frame(void) {
    dirty       = false;
    segment     = 0;
    position    = 0;
    frame_start = timer_read32();
    start_transfer(frame[0].length);
}

void I2C1_EV_IRQHandler(void) {
    uint32_t isr = I2C1->ISR;
    if (isr & ERRORS) {
        fail();
        return;
    }
    if (isr & I2C_ISR_TXIS) {
        uint8_t at = position++;
        I2C1->TXDR = at == 0 ? frame[segment].reg : frame[segment].data[at - 1];
    }
    if (isr & I2C_ISR_STOPF) {
        I2C1->ICR = I2C_ICR_STOPCF;
        if (segment + 1U < ARRAY_SIZE(frame)) {
            segment++;
            position = 0;
            start_transfer(frame[segment].length);
        } else if (dirty) {
            start_frame();
        } else {
            I2C1->CR1 = I2C_CR1_PE;
            busy      = false;
        }
    }
}

void I2C1_ER_IRQHandler(void) {
    fail();
}

static void init(void) {
    pins_init();

    RCC->CCIPR1 &= ~RCC_CCIPR1_I2C1SEL;
    RCC->APB1ENR1 |= RCC_APB1ENR1_I2C1EN;
    (void)RCC->APB1ENR1;

    I2C1->CR1     = 0;
    I2C1->TIMINGR = TIMING;

    NVIC_SetPriority(I2C1_EV_IRQn, (1U << __NVIC_PRIO_BITS) - 1U);
    NVIC_SetPriority(I2C1_ER_IRQn, (1U << __NVIC_PRIO_BITS) - 1U);
    NVIC_EnableIRQ(I2C1_EV_IRQn);
    NVIC_EnableIRQ(I2C1_ER_IRQn);

    setup();
}

static void flush(void) {
    if (!ok) {
        if (timer_elapsed32(last_attempt) >= RETRY_MS) {
            setup();
        }
        return;
    }
    if (busy) {
        if (timer_elapsed32(frame_start) >= FRAME_TIMEOUT_MS) {
            fail();
        }
        return;
    }
    if (dirty) {
        busy      = true;
        I2C1->CR1 = I2C_CR1_PE | IRQS;
        start_frame();
    }
}

static uint8_t level = 255;

void wooting_rgb_level(uint8_t next) {
    level = next;
}

static void set_color(int index, uint8_t red, uint8_t green, uint8_t blue) {
    if (index < 0 || index >= RGB_MATRIX_LED_COUNT) {
        return;
    }
    uint8_t  led    = leds[index];
    uint8_t *rgb    = &pwm[led < 90 ? 3U * led : PWM_0_COUNT + 3U * (led - 90U)];
    uint8_t  next[3];
    lighting_pwm(next, red, green, blue, level);
    if (memcmp(rgb, next, sizeof(next)) != 0) {
        memcpy(rgb, next, sizeof(next));
        dirty = true;
    }
}

static void set_color_all(uint8_t red, uint8_t green, uint8_t blue) {
    for (int i = 0; i < RGB_MATRIX_LED_COUNT; i++) {
        set_color(i, red, green, blue);
    }
}

const rgb_matrix_driver_t rgb_matrix_driver = {
    .init          = init,
    .flush         = flush,
    .set_color     = set_color,
    .set_color_all = set_color_all,
};
