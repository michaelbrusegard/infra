# QMK running with USB up and interrupts on feeds the watchdog every pass.
# A watchdog reset from that state (GIE on, IERs enabled, USB on the bus)
# brings the gate back, which starts QMK cleanly again; at the next reset the
# chord pressed in the window goes to recovery.
set $scn = 2
first_boot
run_gate
check_qmk_start
set $spin_hits = 0
break *$spin_load
commands
  silent
  set $spin_hits = $spin_hits + 1
  if $spin_hits % 8 == 0
    irq 96
  end
  continue
end
break *$wait_load
commands
  silent
  irq 96
  continue
end
break housekeeping_task
continue
reg8 0xf02f50
expect $r8v 0x71 qmk_on_the_bus
expect ($psw&1) 1 qmk_runs_with_GIE_on
reg8 0xf01105
expect ($r8v!=0) 1 qmk_IRQ_9_enabled
expect_wdt_armed
set *(unsigned char *)0xf01f07 = 0
continue
reg8 0xf01f07
expect $r8v 0x5c fed_by_the_next_housekeeping_pass
expect_wdt_setup 0x80
watchdog_reset
set $scn = 2
run_gate
check_qmk_start
set $spin_hits = 0
break *$spin_load
commands
  silent
  set $spin_hits = $spin_hits + 1
  if $spin_hits % 8 == 0
    irq 96
  end
  continue
end
break *$wait_load
commands
  silent
  irq 96
  continue
end
break housekeeping_task
continue
reg8 0xf02f50
expect $r8v 0x71 qmk_on_the_bus_again
watchdog_reset
set $scn = 1
run_gate
expect $pc 0x1e000 recovery_with_the_chord_after_watchdog_reset
check_handoff
expect_wdt_recovery
