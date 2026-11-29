#include "scan_select.h"

#include <stm32u5xx.h>

/* Sets or resets each of PA0, PA1, PA4 and PA5 by one bit of the address. */
#define LINE(address, bit, pin) (((address) >> (bit) & 1U) ? 1UL << (pin) : 1UL << ((pin) + 16))
#define ADDRESS_BSRR(a) (LINE(a, 0, 0) | LINE(a, 1, 1) | LINE(a, 2, 4) | LINE(a, 3, 5))

static const uint32_t address_bsrr[SCAN_SELECT_ADDRESSES] = {
    ADDRESS_BSRR(0),  ADDRESS_BSRR(1),  ADDRESS_BSRR(2),  ADDRESS_BSRR(3),  ADDRESS_BSRR(4),  ADDRESS_BSRR(5),  ADDRESS_BSRR(6),  ADDRESS_BSRR(7),
    ADDRESS_BSRR(8),  ADDRESS_BSRR(9),  ADDRESS_BSRR(10), ADDRESS_BSRR(11), ADDRESS_BSRR(12), ADDRESS_BSRR(13), ADDRESS_BSRR(14), ADDRESS_BSRR(15),
};

/* Bank 0's line is PA15, the others PC10 to PC12. */
static const struct {
  bool on_port_c;
  uint16_t pin;
  uint8_t adc_channel;
} banks[SCAN_SELECT_BANKS] = {
  {false, 1U << 15, 1},
  {true, 1U << 10, 2},
  {true, 1U << 11, 3},
  {true, 1U << 12, 4},
};

bool scan_select_address(uint8_t address) {
  if (address >= SCAN_SELECT_ADDRESSES) {
    return false;
  }
  GPIOA->BSRR = address_bsrr[address];
  return true;
}

void scan_select_banks(void) {
  for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
    (banks[bank].on_port_c ? GPIOC : GPIOA)->BRR = banks[bank].pin;
  }
}

void scan_select_sequence(void) {
  for (uint8_t bank = 0; bank < SCAN_SELECT_BANKS; bank++) {
    ADC1->PCSEL |= 1UL << banks[bank].adc_channel;
  }
  ADC1->SQR1 = (SCAN_SELECT_BANKS - 1U) << ADC_SQR1_L_Pos | (uint32_t)banks[0].adc_channel << ADC_SQR1_SQ1_Pos |
               (uint32_t)banks[1].adc_channel << ADC_SQR1_SQ2_Pos | (uint32_t)banks[2].adc_channel << ADC_SQR1_SQ3_Pos |
               (uint32_t)banks[3].adc_channel << ADC_SQR1_SQ4_Pos;
}
