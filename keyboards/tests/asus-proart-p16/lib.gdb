# Shared steps for the slot-B simulator runs. test.sh passes $gate_loop, the
# gate's first loop instruction. Only the image is loaded: everything outside
# slot B reads as zeros, and the runs stop at the factory recovery entry,
# 0x1e000, without running it.
#
# The simulator has no peripherals: the IT8252 window is plain memory, filled
# with zeros. These steps play the parts the runs need:
# - the boot ROM's last act: slot B's vector page mapped at 0, then a jump to 0
# - the scanner, from a scenario timeline, as Forte's behaves: a snapshot of
#   the result bytes, reported through IRQ 9 (ISR1 bit 1) or bit 2 at
#   0xF01D33, only when the keys change; otherwise, once the gate has
#   restarted it, all keys read up and nothing is reported. Keys down at reset
#   count as already reported.
# - plain memory keeps write-1-to-clear bits, so ISR1 and 0xF01D33 are written
#   whole at every poll
set pagination off
set confirm off
set $checks = 0
set $fails = 0
target sim --memory-fill 0 --memory-region 0x0,0x40000 --memory-region 0x80000,0x3000 --memory-region 0xf01000,0x3000
load

define expect
  set $checks = $checks + 1
  if ($arg0) != ($arg1)
    set $fails = $fails + 1
    echo FAIL $arg2:
    printf " got 0x%x, want 0x%x\n", (unsigned int)($arg0), (unsigned int)($arg1)
  end
end

define reg8
  set $r8v = *(unsigned char *)($arg0)
end

# The boot ROM maps the slot's last 1 KiB page at address 0 (0x0ebe) and
# jumps to 0. Here: copy slot B's vector page to 0 and run its first word.
define enter_at_vector0
  set $i = 0
  while $i < 0x80
    set *(unsigned int *)$i = *(unsigned int *)(0x31400 + $i)
    set $i = $i + 4
  end
  set $psw = $psw_at_reset
  set $pc = 0
  stepi
  expect $pc 0x20400 vector_0_jumps_to_slot_B_reset
end

define first_boot
  break *0x20400
  run
  delete
  set $psw_at_reset = $psw
  set $i = 0
  while $i < 16
    set *(unsigned char *)(0xf01d10 + $i) = 0xff
    set $i = $i + 1
  end
  enter_at_vector0
end

# Scenario timelines, by the time in ms since the gate's first poll: $del
# (Delete, sense 4 strobe 15), $rt (Right, sense 2 strobe 15), $q (Q, sense 0
# strobe 2), $os/$om (another key: strobe and sense mask), $alive (the
# scanner reports changes), $ready_bit (reports through 0xF01D33 bit 2 instead
# of IRQ 9) and $stuck (a snapshot and ready bit that no restart clears). The
# gate's window is 1000 ms.
define scene
  set $del = 0
  set $rt = 0
  set $q = 0
  set $os = 0
  set $om = 0
  set $alive = 1
  set $ready_bit = 0
  set $stuck = 0
  set $t = $arg0
  # 1 the chord: Delete at 200 ms, Right at 300 ms, both up at 700 ms
  if $scn == 1
    set $del = $t >= 200 && $t < 700
    set $rt = $t >= 300 && $t < 700
  end
  # 2 nothing pressed
  # 3 Delete alone
  if $scn == 3
    set $del = $t >= 200 && $t < 700
  end
  # 4 Right alone
  if $scn == 4
    set $rt = $t >= 200 && $t < 700
  end
  # 5 the chord from 1000 ms, just after the window
  if $scn == 5
    set $del = $t >= 1000
    set $rt = $t >= 1000
  end
  # 6 the chord at the window's last 50 ms
  if $scn == 6
    set $del = $t >= 950
    set $rt = $t >= 950
  end
  # 7 the scanner never reports; the bytes stay idle
  if $scn == 7
    set $alive = 0
  end
  # 8 the scanner never reports, though the bytes show the chord
  if $scn == 8
    set $alive = 0
    set $del = $t >= 200
    set $rt = $t >= 200
  end
  # 9 stale: the chord's bytes and a ready bit the restart doesn't clear
  if $scn == 9
    set $stuck = 1
    set $del = 1
    set $rt = 1
  end
  # 10 stale: Q's bytes and a ready bit the restart doesn't clear
  if $scn == 10
    set $stuck = 1
    set $q = 1
  end
  # 11 Delete, then Right after Delete is up: never together
  if $scn == 11
    set $del = $t >= 200 && $t < 300
    set $rt = $t >= 400 && $t < 500
  end
  # 12 the chord, reported through 0xF01D33 bit 2 only
  if $scn == 12
    set $ready_bit = 1
    set $del = $t >= 200 && $t < 700
    set $rt = $t >= 300 && $t < 700
  end
  # 13 the chord held from reset and never released: never reported
  if $scn == 13
    set $del = 1
    set $rt = 1
  end
  # 14 Delete held from reset, Right pressed at 500 ms
  if $scn == 14
    set $del = 1
    set $rt = $t >= 500
  end
  # 15 the chord with A also down
  if $scn == 15
    set $del = $t >= 200 && $t < 700
    set $rt = $t >= 300 && $t < 700
    set $os = 2
    set $om = 0x80
  end
  set $sig = $del + 2 * $rt + 4 * $q + 8 * $om + 4096 * $os
end

define scan_bytes
  set $i = 0
  while $i < 16
    set *(unsigned char *)(0xf01d10 + $i) = 0xff
    set $i = $i + 1
  end
  if $arg0
    if $del
      set *(unsigned char *)0xf01d1f &= ~0x10
    end
    if $rt
      set *(unsigned char *)0xf01d1f &= ~0x04
    end
    if $q
      set *(unsigned char *)0xf01d12 &= ~0x01
    end
    if $om
      set *(unsigned char *)(0xf01d10 + $os) &= ~$om
    end
  end
end

define apply_scene
  set *(unsigned char *)0xf01101 = 0
  set *(unsigned char *)0xf01d33 = 0x01
  if $stuck
    scan_bytes 1
    set *(unsigned char *)0xf01d33 = 0x05
  else
    if $alive && $sig != $applied
      scan_bytes 1
      if $ready_bit
        set *(unsigned char *)0xf01d33 = 0x05
      else
        set *(unsigned char *)0xf01101 = 0x02
      end
      set $applied = $sig
      set $reported = $reported + 1
    else
      scan_bytes !$alive
    end
  end
end

# Runs the gate until it reaches recovery (0x1e000) or QMK (main). At each
# poll the scanner shows the state at that poll's time. On the way to
# recovery the handoff is followed (follow_handoff).
define run_gate
  break *$gate_loop
  set $bp_loop = $bpnum
  break *gate_poll
  set $bp_poll = $bpnum
  break *it8252_recovery_handoff
  set $bp_handoff = $bpnum
  break *main
  set $bp_main = $bpnum
  set $passes = 0
  set $reported = 0
  set $off_schedule = 0
  set $gie_in_gate = 0
  set $last_ms = -1
  continue
  expect $pc $gate_loop gate_reaches_its_loop
  delete $bp_loop
  expect_wdt 0x4b00
  reg8 0xf01805
  expect $r8v 0xa6 crumb_0_gate_ran
  reg8 0xf01806
  expect $r8v 0x10 crumb_1_in_the_window
  scene 0
  set $applied = $sig
  while 1
    continue
    if $pc != gate_poll
      loop_break
    end
    if $r0 != $passes * 66
      set $off_schedule = $off_schedule + 1
    end
    if $psw & 1
      set $gie_in_gate = 1
    end
    set $last_ms = $r0 / 66
    set $passes = $passes + 1
    scene $last_ms
    apply_scene
  end
  delete $bp_poll
  delete $bp_main
  delete $bp_handoff
  expect $gie_in_gate 0 interrupts_off_throughout_the_gate
  expect $off_schedule 0 one_poll_per_66_WNCKR_waits
  if $pc == it8252_recovery_handoff
    follow_handoff
  end
end

# From the first instruction of it8252_recovery_handoff to the recovery
# entry. The watchdog is first set as QMK leaves it, unfed, so the check at
# the first delay shows the handoff itself set recovery's 600 s.
define follow_handoff
  expect $pc it8252_recovery_handoff at_the_handoff
  set *(unsigned char *)0xf01f09 = 0x00
  set *(unsigned char *)0xf01f06 = 0x80
  set *(unsigned char *)0xf01f07 = 0
  break *stock_delay_ms
  set $bp_delay = $bpnum
  continue
  expect $pc stock_delay_ms at_the_handoffs_first_delay
  expect $r0 5 the_5_ms_delay
  echo WDT-CHECK handoff before its delays\n
  expect_wdt 0x4b00
  delete $bp_delay
  break *0x1e000
  set $bp_recovery = $bpnum
  continue
  delete $bp_recovery
end

# State at the recovery entry, as stock leaves it at 0xe3ae.
define check_handoff
  expect $pc 0x1e000 at_recovery_entry
  reg8 0xf020ff
  expect $r8v 0x99 handoff_marker_0x99
  reg8 0xf02f50
  expect $r8v 0x08 usb_off_the_bus
  expect ($psw&1) 0 GIE_off
  set $g = 0
  set $bad = 0
  while $g < 13
    if $g < 4
      set $ier = *(unsigned char *)(0xf01104 + $g)
    else
      set $ier = *(unsigned char *)(0xf01115 + 4 * ($g - 4))
    end
    if $ier != 0
      set $bad = $bad + 1
    end
    set $g = $g + 1
  end
  expect $bad 0 every_IER_0
  reg8 0xf01e21
  expect $r8v 0x40 stock_init_0xf01e21
  reg8 0xf01e20
  expect $r8v 0x80 stock_init_0xf01e20
  reg8 0xf01e40
  expect $r8v 0x03 stock_init_0xf01e40
end

# QMK's main as the gate leaves it: interrupts off and masked, no handoff,
# the watchdog at QMK's 4 s and just fed.
define check_qmk_start
  expect $pc main at_qmk_main
  expect ($psw&1) 0 GIE_off_at_main
  set $g = 0
  set $bad = 0
  while $g < 13
    if $g < 4
      set $ier = *(unsigned char *)(0xf01104 + $g)
    else
      set $ier = *(unsigned char *)(0xf01115 + 4 * ($g - 4))
    end
    if $ier != 0
      set $bad = $bad + 1
    end
    set $g = $g + 1
  end
  expect $bad 0 every_IER_0_at_main
  reg8 0xf01806
  expect $r8v 0x20 crumb_1_QMK_started
  expect_wdt_armed
end

define print_crumbs
  printf "CRUMBS %02x %02x %02x %02x %02x\n", *(unsigned char *)0xf01805, *(unsigned char *)0xf01806, *(unsigned char *)0xf01807, *(unsigned char *)0xf01808, *(unsigned char *)0xf01809
end

define print_wdt
  echo WDT $arg0
  printf " ETWCFG=%02x ET1PSR=%02x ET1CNT=%02x%02x ETWCTRL=%02x EWDCNT=%02x%02x EWDKEYR=%02x\n", *(unsigned char *)0xf01f01, *(unsigned char *)0xf01f02, *(unsigned char *)0xf01f03, *(unsigned char *)0xf01f04, *(unsigned char *)0xf01f05, *(unsigned char *)0xf01f09, *(unsigned char *)0xf01f06, *(unsigned char *)0xf01f07
end

# Factory recovery's setup (0x1e13c) with a count of $arg0 32 Hz ticks.
define expect_wdt_setup
  reg8 0xf01f01
  expect $r8v 0x30 ETWCFG_0x30
  reg8 0xf01f02
  expect $r8v 0x02 ET1PSR_2
  reg8 0xf01f03
  expect $r8v 0xff ET1CNTLHR_ff
  reg8 0xf01f04
  expect $r8v 0xff ET1CNTLLR_ff
  reg8 0xf01f05
  expect $r8v 0x10 ETWCTRL_0x10
  reg8 0xf01f09
  expect $r8v (($arg0)>>8) EWDCNTLHR
  reg8 0xf01f06
  expect $r8v (($arg0)&0xff) EWDCNTLLR
end

# The setup, then the reload key.
define expect_wdt
  expect_wdt_setup $arg0
  reg8 0xf01f07
  expect $r8v 0x5c EWDKEYR_reload_key_0x5c
end

# QMK's watchdog: 4 s.
define expect_wdt_armed
  expect_wdt 0x80
end

define expect_wdt_recovery
  expect_wdt 0x4b00
end

define expect_wdt_untouched
  set $i = 0
  set $bad = 0
  while $i < 16
    if *(unsigned char *)(0xf01f00 + $i) != 0
      set $bad = $bad + 1
    end
    set $i = $i + 1
  end
  expect $bad 0 watchdog_registers_untouched
end

# A watchdog reset as the worst case the simulator can show: the core starts
# again from the vector page with every peripheral register as QMK left it,
# and the scanner holds a stale result with Q down and the ready bit set
# until the scenario's first poll.
define watchdog_reset
  delete
  set $i = 0
  while $i < 16
    set *(unsigned char *)(0xf01d10 + $i) = 0xff
    set $i = $i + 1
  end
  set *(unsigned char *)0xf01d12 = 0xfe
  set *(unsigned char *)0xf01d33 = 0x05
  enter_at_vector0
end

# INTC interrupt as the HW1 entry delivers it (sim.gdb).
define irq
  set *(unsigned char *)0xf01110 = $arg0 + 16
  call (void)it8252_irq_dispatch()
end
