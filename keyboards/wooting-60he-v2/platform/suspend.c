#include "action.h"
#include "action_util.h"
#include "suspend.h"
#include "wait.h"

void suspend_power_down(void) {
    suspend_power_down_quantum();
    wait_ms(17);
}

void suspend_wakeup_init(void) {
    clear_mods();
    clear_weak_mods();
    clear_keys();
    suspend_wakeup_init_quantum();
}
