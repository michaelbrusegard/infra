// No unique ID is known for the IT8252; QMK features that need one stay off.
#include "hardware_id.h"

hardware_id_t get_hardware_id(void) {
    hardware_id_t id = {0};
    return id;
}
