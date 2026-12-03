// QMK suspend hooks, called by the it8252 protocol while the USB bus is
// suspended and when it resumes. There is no CPU power-down: stock's suspend
// hook (0x34b2) is empty too.
#include "suspend.h"
#include "action_util.h"
#include "host.h"

void suspend_power_down(void) {
    suspend_power_down_quantum();
}

// As QMK's ChibiOS platform: forget keys and mods without sending, release
// system and consumer usages, then the quantum and keyboard hooks.
void suspend_wakeup_init(void) {
    clear_mods();
    clear_weak_mods();
    clear_keys();
#ifdef EXTRAKEY_ENABLE
    host_system_send(0);
    host_consumer_send(0);
#endif
    suspend_wakeup_init_quantum();
}
