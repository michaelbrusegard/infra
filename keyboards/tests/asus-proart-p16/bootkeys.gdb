# After sim.gdb ran QMK behind the gate: Delete (4, 15)
# alone, or Delete with Right (2, 15) for less than 2 s, keeps QMK running;
# both held for 2 s hand over to factory recovery as stock does. run_ms is
# sim.gdb's loops, one tick per main-loop pass, stopping at the handoff.
break *it8252_recovery_handoff
define run_ms
  set $m = 0
  while $m < $arg0 && $pc != it8252_recovery_handoff
    continue
    while $pc == $wait_load
      irq 96
      continue
    end
    if $pc != it8252_recovery_handoff
      host_poll
      irq 96
      reg8 0xf01105
      if $r8v & 0x02
        set *(unsigned char *)0xf01d33 = 0
        irq 9
      end
    end
    set $m = $m + 1
  end
end
down 4 15
run_ms 2500
expect ($pc==it8252_recovery_handoff) 0 delete_alone_keeps_qmk
down 2 15
run_ms 1500
up 4 15
up 2 15
run_ms 1000
expect ($pc==it8252_recovery_handoff) 0 a_1500_ms_hold_keeps_qmk
down 4 15
down 2 15
set $t0 = timer_count
run_ms 2600
expect ($pc==it8252_recovery_handoff) 1 a_2_s_hold_enters_recovery
set $held = timer_count - $t0
expect ($held>=2000&&$held<=2020) 1 after_2_s
printf "BOOTKEYS held=%d ms\n", $held
delete
follow_handoff
check_handoff
expect_wdt_recovery
reg8 0xf01806
expect $r8v 0x22 crumb_1_bootloader_jump_from_QMK
print_crumbs
