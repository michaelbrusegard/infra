# An exception while the gate runs: the CPU enters the exception vector, and
# with the gate, crt0's fault stub records it and goes to recovery, through
# the handoff's 600 s watchdog.
first_boot
break *$gate_loop
continue
delete
set $pc = __exception
break *it8252_recovery_handoff
continue
delete
follow_handoff
check_handoff
expect_wdt_recovery
expect it8252_fault.kind 1 fault_recorded_as_exception
reg8 0xf01806
expect $r8v 0x13 crumb_1_fault_in_the_window
print_crumbs
