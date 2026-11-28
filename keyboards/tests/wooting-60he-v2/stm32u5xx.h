#pragma once

#include_next <stm32u5xx.h>

#undef RCC
#undef ICACHE
#undef DWT
#undef PWR
#undef SYSCFG
#undef GPIOA
#undef GPIOC
#undef ADC1
#undef ADC2
#undef ADC12_COMMON
#undef FLASH

extern SYSCFG_TypeDef     fake_syscfg;
extern GPIO_TypeDef       fake_gpioa, fake_gpioc;
extern ADC_TypeDef        fake_adc2;
extern ADC_Common_TypeDef fake_adc12;

RCC_TypeDef    *fake_rcc(void);
ICACHE_TypeDef *fake_icache(void);
DWT_Type       *fake_dwt(void);
PWR_TypeDef   *fake_pwr(void);
FLASH_TypeDef *fake_flash(void);
ADC_TypeDef   *fake_adc1(void);
/* A read of ADC1's data register, which takes its reading and clears EOC. */
uint32_t fake_adc1_dr(void);
#define SCAN_SELECT_DR (fake_adc1_dr())

/* Status bits the hardware sets in reply to a write are modelled on each access. */
#define RCC (fake_rcc())
#define ICACHE (fake_icache())
#define DWT (fake_dwt())
#define ADC1 (fake_adc1())
#define PWR (fake_pwr())
#define FLASH (fake_flash())
#define SYSCFG (&fake_syscfg)
/*
 * Each access first applies the last BSRR or BRR write to ODR, as the port
 * would, so ODR holds the pins' levels. Set wins over reset in one BSRR write.
 */
static inline GPIO_TypeDef *fake_gpio(GPIO_TypeDef *port) {
    uint32_t set = port->BSRR & 0xFFFFU, reset = (port->BSRR >> 16) | port->BRR;
    port->ODR    = (port->ODR & ~reset) | set;
    port->BSRR = port->BRR = 0;
    return port;
}
#define GPIOA (fake_gpio(&fake_gpioa))
#define GPIOC (fake_gpio(&fake_gpioc))
#define ADC2 (&fake_adc2)
#define ADC12_COMMON (&fake_adc12)

/* For the scanner: its timers, its interrupt and the barriers it orders the scan queue with. */
#undef TIM1
#undef TIM2
extern TIM_TypeDef fake_tim1, fake_tim2;
/* Each access to TIM2 takes CPU time, so a wait that polls it ends. */
TIM_TypeDef *fake_tim2_access(void);
#define TIM1 (&fake_tim1)
#define TIM2 (fake_tim2_access())

#undef NVIC_EnableIRQ
#undef NVIC_DisableIRQ
#undef NVIC_SetPendingIRQ
#undef NVIC_ClearPendingIRQ
#undef NVIC_SetPriority
void fake_nvic_enable(IRQn_Type irq);
void fake_nvic_disable(IRQn_Type irq);
void fake_nvic_set_pending(IRQn_Type irq);
void fake_nvic_clear_pending(IRQn_Type irq);
void fake_nvic_set_priority(IRQn_Type irq, uint32_t priority);
#define NVIC_EnableIRQ fake_nvic_enable
#define NVIC_DisableIRQ fake_nvic_disable
#define NVIC_SetPendingIRQ fake_nvic_set_pending
#define NVIC_ClearPendingIRQ fake_nvic_clear_pending
#define NVIC_SetPriority fake_nvic_set_priority
#define __DMB() __sync_synchronize()
