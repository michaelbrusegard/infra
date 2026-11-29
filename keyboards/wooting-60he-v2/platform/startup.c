#include <stdint.h>
#include <string.h>

#include <stm32u5xx.h>

/*
 * Startup for the STM32U595 application slot behind Wooting's bootloader. The
 * bootloader enters the application through the table at the start of the
 * slot, so the linker script places this table first.
 */

extern uint32_t __stack_top__;
extern uint32_t __data_load__, __data_start__, __data_end__;
extern uint32_t __bss_start__, __bss_end__;

void SystemInit(void);
int  main(void);
void Reset_Handler(void);
void startup_reset(void);

void Default_Handler(void) {
    __disable_irq();
    for (;;) {
    }
}

#define WEAK_HANDLER(name) void name(void) __attribute__((weak, alias("Default_Handler")))

WEAK_HANDLER(NMI_Handler);
WEAK_HANDLER(HardFault_Handler);
WEAK_HANDLER(MemManage_Handler);
WEAK_HANDLER(BusFault_Handler);
WEAK_HANDLER(UsageFault_Handler);
WEAK_HANDLER(SecureFault_Handler);
WEAK_HANDLER(SVC_Handler);
WEAK_HANDLER(DebugMon_Handler);
WEAK_HANDLER(PendSV_Handler);
WEAK_HANDLER(SysTick_Handler);
WEAK_HANDLER(WWDG_IRQHandler);
WEAK_HANDLER(PVD_PVM_IRQHandler);
WEAK_HANDLER(RTC_IRQHandler);
WEAK_HANDLER(RTC_S_IRQHandler);
WEAK_HANDLER(TAMP_IRQHandler);
WEAK_HANDLER(RAMCFG_IRQHandler);
WEAK_HANDLER(FLASH_IRQHandler);
WEAK_HANDLER(FLASH_S_IRQHandler);
WEAK_HANDLER(GTZC_IRQHandler);
WEAK_HANDLER(RCC_IRQHandler);
WEAK_HANDLER(RCC_S_IRQHandler);
WEAK_HANDLER(EXTI0_IRQHandler);
WEAK_HANDLER(EXTI1_IRQHandler);
WEAK_HANDLER(EXTI2_IRQHandler);
WEAK_HANDLER(EXTI3_IRQHandler);
WEAK_HANDLER(EXTI4_IRQHandler);
WEAK_HANDLER(EXTI5_IRQHandler);
WEAK_HANDLER(EXTI6_IRQHandler);
WEAK_HANDLER(EXTI7_IRQHandler);
WEAK_HANDLER(EXTI8_IRQHandler);
WEAK_HANDLER(EXTI9_IRQHandler);
WEAK_HANDLER(EXTI10_IRQHandler);
WEAK_HANDLER(EXTI11_IRQHandler);
WEAK_HANDLER(EXTI12_IRQHandler);
WEAK_HANDLER(EXTI13_IRQHandler);
WEAK_HANDLER(EXTI14_IRQHandler);
WEAK_HANDLER(EXTI15_IRQHandler);
WEAK_HANDLER(IWDG_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel0_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel1_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel2_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel3_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel4_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel5_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel6_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel7_IRQHandler);
WEAK_HANDLER(ADC1_2_IRQHandler);
WEAK_HANDLER(DAC1_IRQHandler);
WEAK_HANDLER(FDCAN1_IT0_IRQHandler);
WEAK_HANDLER(FDCAN1_IT1_IRQHandler);
WEAK_HANDLER(TIM1_BRK_IRQHandler);
WEAK_HANDLER(TIM1_UP_IRQHandler);
WEAK_HANDLER(TIM1_TRG_COM_IRQHandler);
WEAK_HANDLER(TIM1_CC_IRQHandler);
WEAK_HANDLER(TIM2_IRQHandler);
WEAK_HANDLER(TIM3_IRQHandler);
WEAK_HANDLER(TIM4_IRQHandler);
WEAK_HANDLER(TIM5_IRQHandler);
WEAK_HANDLER(TIM6_IRQHandler);
WEAK_HANDLER(TIM7_IRQHandler);
WEAK_HANDLER(TIM8_BRK_IRQHandler);
WEAK_HANDLER(TIM8_UP_IRQHandler);
WEAK_HANDLER(TIM8_TRG_COM_IRQHandler);
WEAK_HANDLER(TIM8_CC_IRQHandler);
WEAK_HANDLER(I2C1_EV_IRQHandler);
WEAK_HANDLER(I2C1_ER_IRQHandler);
WEAK_HANDLER(I2C2_EV_IRQHandler);
WEAK_HANDLER(I2C2_ER_IRQHandler);
WEAK_HANDLER(SPI1_IRQHandler);
WEAK_HANDLER(SPI2_IRQHandler);
WEAK_HANDLER(USART1_IRQHandler);
WEAK_HANDLER(USART2_IRQHandler);
WEAK_HANDLER(USART3_IRQHandler);
WEAK_HANDLER(UART4_IRQHandler);
WEAK_HANDLER(UART5_IRQHandler);
WEAK_HANDLER(LPUART1_IRQHandler);
WEAK_HANDLER(LPTIM1_IRQHandler);
WEAK_HANDLER(LPTIM2_IRQHandler);
WEAK_HANDLER(TIM15_IRQHandler);
WEAK_HANDLER(TIM16_IRQHandler);
WEAK_HANDLER(TIM17_IRQHandler);
WEAK_HANDLER(COMP_IRQHandler);
WEAK_HANDLER(OTG_HS_IRQHandler);
WEAK_HANDLER(CRS_IRQHandler);
WEAK_HANDLER(FMC_IRQHandler);
WEAK_HANDLER(OCTOSPI1_IRQHandler);
WEAK_HANDLER(PWR_S3WU_IRQHandler);
WEAK_HANDLER(SDMMC1_IRQHandler);
WEAK_HANDLER(SDMMC2_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel8_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel9_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel10_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel11_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel12_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel13_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel14_IRQHandler);
WEAK_HANDLER(GPDMA1_Channel15_IRQHandler);
WEAK_HANDLER(I2C3_EV_IRQHandler);
WEAK_HANDLER(I2C3_ER_IRQHandler);
WEAK_HANDLER(SAI1_IRQHandler);
WEAK_HANDLER(SAI2_IRQHandler);
WEAK_HANDLER(TSC_IRQHandler);
WEAK_HANDLER(RNG_IRQHandler);
WEAK_HANDLER(FPU_IRQHandler);
WEAK_HANDLER(HASH_IRQHandler);
WEAK_HANDLER(LPTIM3_IRQHandler);
WEAK_HANDLER(SPI3_IRQHandler);
WEAK_HANDLER(I2C4_ER_IRQHandler);
WEAK_HANDLER(I2C4_EV_IRQHandler);
WEAK_HANDLER(MDF1_FLT0_IRQHandler);
WEAK_HANDLER(MDF1_FLT1_IRQHandler);
WEAK_HANDLER(MDF1_FLT2_IRQHandler);
WEAK_HANDLER(MDF1_FLT3_IRQHandler);
WEAK_HANDLER(UCPD1_IRQHandler);
WEAK_HANDLER(ICACHE_IRQHandler);
WEAK_HANDLER(LPTIM4_IRQHandler);
WEAK_HANDLER(DCACHE1_IRQHandler);
WEAK_HANDLER(ADF1_IRQHandler);
WEAK_HANDLER(ADC4_IRQHandler);
WEAK_HANDLER(LPDMA1_Channel0_IRQHandler);
WEAK_HANDLER(LPDMA1_Channel1_IRQHandler);
WEAK_HANDLER(LPDMA1_Channel2_IRQHandler);
WEAK_HANDLER(LPDMA1_Channel3_IRQHandler);
WEAK_HANDLER(DMA2D_IRQHandler);
WEAK_HANDLER(DCMI_PSSI_IRQHandler);
WEAK_HANDLER(OCTOSPI2_IRQHandler);
WEAK_HANDLER(MDF1_FLT4_IRQHandler);
WEAK_HANDLER(MDF1_FLT5_IRQHandler);
WEAK_HANDLER(CORDIC_IRQHandler);
WEAK_HANDLER(FMAC_IRQHandler);
WEAK_HANDLER(LSECSSD_IRQHandler);
WEAK_HANDLER(USART6_IRQHandler);
WEAK_HANDLER(I2C5_ER_IRQHandler);
WEAK_HANDLER(I2C5_EV_IRQHandler);
WEAK_HANDLER(I2C6_ER_IRQHandler);
WEAK_HANDLER(I2C6_EV_IRQHandler);
WEAK_HANDLER(HSPI1_IRQHandler);

typedef void (*vector_t)(void);

/* Indexed by IRQn so each handler sits in the slot stm32u595xx.h gives it. */
__attribute__((section(".vectors"), used)) const vector_t vector_table[16 + 132] = {
    [0]  = (vector_t)&__stack_top__,
    [1]  = Reset_Handler,
    [2]  = NMI_Handler,
    [3]  = HardFault_Handler,
    [4]  = MemManage_Handler,
    [5]  = BusFault_Handler,
    [6]  = UsageFault_Handler,
    [7]  = SecureFault_Handler,
    [11] = SVC_Handler,
    [12] = DebugMon_Handler,
    [14] = PendSV_Handler,
    [15] = SysTick_Handler,
    [16 + WWDG_IRQn] = WWDG_IRQHandler,
    [16 + PVD_PVM_IRQn] = PVD_PVM_IRQHandler,
    [16 + RTC_IRQn] = RTC_IRQHandler,
    [16 + RTC_S_IRQn] = RTC_S_IRQHandler,
    [16 + TAMP_IRQn] = TAMP_IRQHandler,
    [16 + RAMCFG_IRQn] = RAMCFG_IRQHandler,
    [16 + FLASH_IRQn] = FLASH_IRQHandler,
    [16 + FLASH_S_IRQn] = FLASH_S_IRQHandler,
    [16 + GTZC_IRQn] = GTZC_IRQHandler,
    [16 + RCC_IRQn] = RCC_IRQHandler,
    [16 + RCC_S_IRQn] = RCC_S_IRQHandler,
    [16 + EXTI0_IRQn] = EXTI0_IRQHandler,
    [16 + EXTI1_IRQn] = EXTI1_IRQHandler,
    [16 + EXTI2_IRQn] = EXTI2_IRQHandler,
    [16 + EXTI3_IRQn] = EXTI3_IRQHandler,
    [16 + EXTI4_IRQn] = EXTI4_IRQHandler,
    [16 + EXTI5_IRQn] = EXTI5_IRQHandler,
    [16 + EXTI6_IRQn] = EXTI6_IRQHandler,
    [16 + EXTI7_IRQn] = EXTI7_IRQHandler,
    [16 + EXTI8_IRQn] = EXTI8_IRQHandler,
    [16 + EXTI9_IRQn] = EXTI9_IRQHandler,
    [16 + EXTI10_IRQn] = EXTI10_IRQHandler,
    [16 + EXTI11_IRQn] = EXTI11_IRQHandler,
    [16 + EXTI12_IRQn] = EXTI12_IRQHandler,
    [16 + EXTI13_IRQn] = EXTI13_IRQHandler,
    [16 + EXTI14_IRQn] = EXTI14_IRQHandler,
    [16 + EXTI15_IRQn] = EXTI15_IRQHandler,
    [16 + IWDG_IRQn] = IWDG_IRQHandler,
    [16 + GPDMA1_Channel0_IRQn] = GPDMA1_Channel0_IRQHandler,
    [16 + GPDMA1_Channel1_IRQn] = GPDMA1_Channel1_IRQHandler,
    [16 + GPDMA1_Channel2_IRQn] = GPDMA1_Channel2_IRQHandler,
    [16 + GPDMA1_Channel3_IRQn] = GPDMA1_Channel3_IRQHandler,
    [16 + GPDMA1_Channel4_IRQn] = GPDMA1_Channel4_IRQHandler,
    [16 + GPDMA1_Channel5_IRQn] = GPDMA1_Channel5_IRQHandler,
    [16 + GPDMA1_Channel6_IRQn] = GPDMA1_Channel6_IRQHandler,
    [16 + GPDMA1_Channel7_IRQn] = GPDMA1_Channel7_IRQHandler,
    [16 + ADC1_2_IRQn] = ADC1_2_IRQHandler,
    [16 + DAC1_IRQn] = DAC1_IRQHandler,
    [16 + FDCAN1_IT0_IRQn] = FDCAN1_IT0_IRQHandler,
    [16 + FDCAN1_IT1_IRQn] = FDCAN1_IT1_IRQHandler,
    [16 + TIM1_BRK_IRQn] = TIM1_BRK_IRQHandler,
    [16 + TIM1_UP_IRQn] = TIM1_UP_IRQHandler,
    [16 + TIM1_TRG_COM_IRQn] = TIM1_TRG_COM_IRQHandler,
    [16 + TIM1_CC_IRQn] = TIM1_CC_IRQHandler,
    [16 + TIM2_IRQn] = TIM2_IRQHandler,
    [16 + TIM3_IRQn] = TIM3_IRQHandler,
    [16 + TIM4_IRQn] = TIM4_IRQHandler,
    [16 + TIM5_IRQn] = TIM5_IRQHandler,
    [16 + TIM6_IRQn] = TIM6_IRQHandler,
    [16 + TIM7_IRQn] = TIM7_IRQHandler,
    [16 + TIM8_BRK_IRQn] = TIM8_BRK_IRQHandler,
    [16 + TIM8_UP_IRQn] = TIM8_UP_IRQHandler,
    [16 + TIM8_TRG_COM_IRQn] = TIM8_TRG_COM_IRQHandler,
    [16 + TIM8_CC_IRQn] = TIM8_CC_IRQHandler,
    [16 + I2C1_EV_IRQn] = I2C1_EV_IRQHandler,
    [16 + I2C1_ER_IRQn] = I2C1_ER_IRQHandler,
    [16 + I2C2_EV_IRQn] = I2C2_EV_IRQHandler,
    [16 + I2C2_ER_IRQn] = I2C2_ER_IRQHandler,
    [16 + SPI1_IRQn] = SPI1_IRQHandler,
    [16 + SPI2_IRQn] = SPI2_IRQHandler,
    [16 + USART1_IRQn] = USART1_IRQHandler,
    [16 + USART2_IRQn] = USART2_IRQHandler,
    [16 + USART3_IRQn] = USART3_IRQHandler,
    [16 + UART4_IRQn] = UART4_IRQHandler,
    [16 + UART5_IRQn] = UART5_IRQHandler,
    [16 + LPUART1_IRQn] = LPUART1_IRQHandler,
    [16 + LPTIM1_IRQn] = LPTIM1_IRQHandler,
    [16 + LPTIM2_IRQn] = LPTIM2_IRQHandler,
    [16 + TIM15_IRQn] = TIM15_IRQHandler,
    [16 + TIM16_IRQn] = TIM16_IRQHandler,
    [16 + TIM17_IRQn] = TIM17_IRQHandler,
    [16 + COMP_IRQn] = COMP_IRQHandler,
    [16 + OTG_HS_IRQn] = OTG_HS_IRQHandler,
    [16 + CRS_IRQn] = CRS_IRQHandler,
    [16 + FMC_IRQn] = FMC_IRQHandler,
    [16 + OCTOSPI1_IRQn] = OCTOSPI1_IRQHandler,
    [16 + PWR_S3WU_IRQn] = PWR_S3WU_IRQHandler,
    [16 + SDMMC1_IRQn] = SDMMC1_IRQHandler,
    [16 + SDMMC2_IRQn] = SDMMC2_IRQHandler,
    [16 + GPDMA1_Channel8_IRQn] = GPDMA1_Channel8_IRQHandler,
    [16 + GPDMA1_Channel9_IRQn] = GPDMA1_Channel9_IRQHandler,
    [16 + GPDMA1_Channel10_IRQn] = GPDMA1_Channel10_IRQHandler,
    [16 + GPDMA1_Channel11_IRQn] = GPDMA1_Channel11_IRQHandler,
    [16 + GPDMA1_Channel12_IRQn] = GPDMA1_Channel12_IRQHandler,
    [16 + GPDMA1_Channel13_IRQn] = GPDMA1_Channel13_IRQHandler,
    [16 + GPDMA1_Channel14_IRQn] = GPDMA1_Channel14_IRQHandler,
    [16 + GPDMA1_Channel15_IRQn] = GPDMA1_Channel15_IRQHandler,
    [16 + I2C3_EV_IRQn] = I2C3_EV_IRQHandler,
    [16 + I2C3_ER_IRQn] = I2C3_ER_IRQHandler,
    [16 + SAI1_IRQn] = SAI1_IRQHandler,
    [16 + SAI2_IRQn] = SAI2_IRQHandler,
    [16 + TSC_IRQn] = TSC_IRQHandler,
    [16 + RNG_IRQn] = RNG_IRQHandler,
    [16 + FPU_IRQn] = FPU_IRQHandler,
    [16 + HASH_IRQn] = HASH_IRQHandler,
    [16 + LPTIM3_IRQn] = LPTIM3_IRQHandler,
    [16 + SPI3_IRQn] = SPI3_IRQHandler,
    [16 + I2C4_ER_IRQn] = I2C4_ER_IRQHandler,
    [16 + I2C4_EV_IRQn] = I2C4_EV_IRQHandler,
    [16 + MDF1_FLT0_IRQn] = MDF1_FLT0_IRQHandler,
    [16 + MDF1_FLT1_IRQn] = MDF1_FLT1_IRQHandler,
    [16 + MDF1_FLT2_IRQn] = MDF1_FLT2_IRQHandler,
    [16 + MDF1_FLT3_IRQn] = MDF1_FLT3_IRQHandler,
    [16 + UCPD1_IRQn] = UCPD1_IRQHandler,
    [16 + ICACHE_IRQn] = ICACHE_IRQHandler,
    [16 + LPTIM4_IRQn] = LPTIM4_IRQHandler,
    [16 + DCACHE1_IRQn] = DCACHE1_IRQHandler,
    [16 + ADF1_IRQn] = ADF1_IRQHandler,
    [16 + ADC4_IRQn] = ADC4_IRQHandler,
    [16 + LPDMA1_Channel0_IRQn] = LPDMA1_Channel0_IRQHandler,
    [16 + LPDMA1_Channel1_IRQn] = LPDMA1_Channel1_IRQHandler,
    [16 + LPDMA1_Channel2_IRQn] = LPDMA1_Channel2_IRQHandler,
    [16 + LPDMA1_Channel3_IRQn] = LPDMA1_Channel3_IRQHandler,
    [16 + DMA2D_IRQn] = DMA2D_IRQHandler,
    [16 + DCMI_PSSI_IRQn] = DCMI_PSSI_IRQHandler,
    [16 + OCTOSPI2_IRQn] = OCTOSPI2_IRQHandler,
    [16 + MDF1_FLT4_IRQn] = MDF1_FLT4_IRQHandler,
    [16 + MDF1_FLT5_IRQn] = MDF1_FLT5_IRQHandler,
    [16 + CORDIC_IRQn] = CORDIC_IRQHandler,
    [16 + FMAC_IRQn] = FMAC_IRQHandler,
    [16 + LSECSSD_IRQn] = LSECSSD_IRQHandler,
    [16 + USART6_IRQn] = USART6_IRQHandler,
    [16 + I2C5_ER_IRQn] = I2C5_ER_IRQHandler,
    [16 + I2C5_EV_IRQn] = I2C5_EV_IRQHandler,
    [16 + I2C6_ER_IRQn] = I2C6_ER_IRQHandler,
    [16 + I2C6_EV_IRQn] = I2C6_EV_IRQHandler,
    [16 + HSPI1_IRQn] = HSPI1_IRQHandler,
};

_Static_assert(HSPI1_IRQn == 131, "vector table is sized for the STM32U595's 132 interrupts");

/* Whether the bootloader loads SP from the table before jumping is unknown. */
__attribute__((naked, noreturn)) void Reset_Handler(void) {
    __asm volatile("ldr sp, =__stack_top__\n\tb startup_reset\n");
}

__attribute__((noreturn, used)) void startup_reset(void) {
    __disable_irq();
    SCB->VTOR = (uint32_t)vector_table;

    /* Nothing the bootloader enabled may fire before its handler is ready. */
    for (uint32_t i = 0; i < sizeof(NVIC->ICER) / sizeof(NVIC->ICER[0]); i++) {
        NVIC->ICER[i] = 0xFFFFFFFFU;
        NVIC->ICPR[i] = 0xFFFFFFFFU;
    }
    SysTick->CTRL = 0;
    SCB->ICSR     = SCB_ICSR_PENDSTCLR_Msk;

    SCB->CPACR |= (3UL << 20) | (3UL << 22);
    __DSB();
    __ISB();

    memcpy(&__data_start__, &__data_load__, (uintptr_t)&__data_end__ - (uintptr_t)&__data_start__);
    memset(&__bss_start__, 0, (uintptr_t)&__bss_end__ - (uintptr_t)&__bss_start__);

    SystemInit();
    __enable_irq();
    main();
    NVIC_SystemReset();
}
