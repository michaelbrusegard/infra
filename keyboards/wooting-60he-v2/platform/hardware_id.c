#include <stm32u5xx.h>

#include "hardware_id.h"

hardware_id_t get_hardware_id(void) {
    hardware_id_t id = {0};
    id.data[0]       = *(const uint32_t *)UID_BASE;
    id.data[1]       = *(const uint32_t *)(UID_BASE + 4);
    id.data[2]       = *(const uint32_t *)(UID_BASE + 8);
    return id;
}
