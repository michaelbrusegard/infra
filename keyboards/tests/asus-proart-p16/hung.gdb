# QMK whose tick never fires hangs calibrating its delay loop and stops
# feeding the watchdog. Its reset brings the gate back, which starts QMK
# again although the scanner shows a stale Q with its ready bit stuck. At
# the next reset the chord pressed in the window goes to recovery.
set $scn = 2
first_boot
run_gate
check_qmk_start
set *(unsigned char *)0xf01f07 = 0
break *$spin_load
ignore $bpnum 5000
continue
expect timer_count 0 no_tick_ever
expect (it8252_spins_per_tick==0) 1 stuck_in_calibration
expect_wdt_setup 0x80
reg8 0xf01f07
expect $r8v 0 not_fed_while_hung
watchdog_reset
set $scn = 10
run_gate
expect $pc main qmk_again_after_watchdog_reset
check_qmk_start
watchdog_reset
set $scn = 1
run_gate
expect $pc 0x1e000 recovery_with_the_chord_after_watchdog_reset
check_handoff
expect_wdt_recovery
reg8 0xf01806
expect $r8v 0x11 crumb_1_chord_in_the_window
