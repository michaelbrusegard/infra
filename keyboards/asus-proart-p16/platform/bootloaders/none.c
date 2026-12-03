// The bootloader is Forte's factory USB recovery (048d:89db): QK_BOOT and the
// Delete + Right hold hand over to it exactly as stock does. QK_REBOOT does
// nothing.
#include "bootloader.h"
#include "gate.h"

void bootloader_jump(void) {
    it8252_handoff_reason(IT8252_HANDOFF_BOOTLOADER);
    it8252_recovery_handoff();
}

void mcu_reset(void) {}
