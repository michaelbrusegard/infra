# An exception at the first instruction of slot B's reset, before reset has
# mapped DLM or set gp and sp: the fault stub maps DLM itself, records the
# fault and goes to recovery. The handoff also sets recovery's watchdog and
# records the fault in breadcrumb 1.
first_boot
set $sp = 0
set $gp = 0
set $pc = __exception
break *it8252_recovery_handoff
continue
delete
follow_handoff
expect_wdt_recovery
reg8 0xf01806
expect $r8v 0x03 crumb_1_fault_before_the_gate
check_handoff
expect it8252_fault.kind 1 fault_recorded_as_exception
