# Runs QMK in nds32le-elf-run from main, where the gate (lib.gdb) left it,
# with the IT8252 register window as plain memory, and plays the hardware
# from gdb.
# There is no interrupt controller, timer, scanner or USB host in the
# simulator, so the script delivers each interrupt the way the HW1 entry does
# (AIVCT, then it8252_irq_dispatch()) and acts as the host on EP1:
# - a tick whenever code polls the clock in wait_ms(), every 8th pass of the
#   delay loop in spin() during calibration, and once per main-loop pass;
# - IRQ 9 after each pass while it is unmasked, as a finished scan would;
# - a host poll of EP1 at the end of each pass, acknowledging what is armed;
# - a SOF in 0x52 at the end of each pass once the host runs the bus ($frames),
#   none while it suspends it. Plain memory has no write-one-to-clear, so the
#   script writes the whole register each pass.
# While the bus is suspended QMK loops in protocol_pre_task; a stop at
# suspend_power_down() ends each of those passes instead of housekeeping_task.
# test.sh passes $spin_load and $wait_load, the timer_count loads in spin()
# and wait_ms(). Lines starting "E " and "R " form the transcript test.sh
# compares with expected.txt.
# Every stop also checks that the watchdog's reload key, 0x5C at EWDKEYR,
# was written since the last one, then clears it.
set pagination off
set confirm off
set $checks = 0
set $fails = 0
set $feed_misses = 0
set $suspend_feeds = 0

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

define irq
  set *(unsigned char *)0xf01110 = $arg0 + 16
  call (void)it8252_irq_dispatch()
end

define down
  set *(unsigned char *)(0xf01d10 + $arg1) &= ~(1 << $arg0)
end

define up
  set *(unsigned char *)(0xf01d10 + $arg1) |= (1 << $arg0)
end

# The host polls EP1: an armed report is printed at its length, its toggle
# and length checked and it is acknowledged, so the next pass moves on. Report
# protocol: keyboard reports are ID 1 and 9 bytes, consumer and system reports
# ID 4 and 3, 3 bytes.
set $toggle = 0
set $reports = 0
define host_poll
  reg8 0xf02f44
  if $r8v & 0x02
    set $rp = (unsigned char *)&'it8252_usb.c'::ep1.report[0]
    set $rlen = 'it8252_usb.c'::ep1.len[0]
    printf "R"
    set $ri = 0
    while $ri < $rlen
      printf " %02x", $rp[$ri]
      set $ri = $ri + 1
    end
    printf "\n"
    expect $rlen ($rp[0]==1?9:3) EP1_report_length_for_its_ID
    expect ($rp[0]==1||$rp[0]==3||$rp[0]==4) 1 EP1_report_ID
    expect (($r8v&0x04)!=0) $toggle EP1_DATA_toggle
    set $ctrl1 = $r8v
    reg8 0xf02f90
    expect $r8v $rp[$rlen-1] EP1_FIFO_last_byte
    set $toggle = !$toggle
    set $reports = $reports + 1
    set *(unsigned char *)0xf02f44 = $ctrl1 & ~0x02
    set *(unsigned char *)0xf02f45 = 0x40
  end
end

# One main-loop pass: run to housekeeping_task, or suspend_power_down() while
# suspended, note whether a scanner pass ended in it (0xf01d33 back to 1, IRQ
# 9 unmasked), then host poll, tick, SOF or none, and the next scan done. The
# pass that enters the suspend loop scans nothing.
# Resume signalling: $k_signals counts the K the firmware starts (0x4A in
# DC_CONTROL), $k_ticks the ticks delivered while it holds one.
set $passes = 0
set $passes_ok = 1
set $loops_run = 0
set $frames = 0
set $bus_reset = 0
set $suspend_entries = 0
set $at_pd = 0
set $k_signals = 0
set $k_ticks = 0
set $in_k = 0
define loops
  set $n = 0
  while $n < $arg0
    continue
    # gdb runs no breakpoint commands inside a user command, so a wait_ms()
    # stop is handled here: a tick, then on to the end of the pass.
    while $pc == $wait_load
      set $waits = $waits + 1
      reg8 0xf02f50
      if $r8v == 0x4a
        if !$in_k
          set $k_signals = $k_signals + 1
          set $in_k = 1
        end
        set $k_ticks = $k_ticks + 1
      end
      irq 96
      continue
    end
    reg8 0xf02f50
    if $r8v != 0x4a
      set $in_k = 0
    end
    set $was_pd = $at_pd
    set $at_pd = ((unsigned int)$pc == (unsigned int)&suspend_power_down)
    reg8 0xf01d33
    set $d33 = $r8v
    reg8 0xf01105
    set $ier1 = $r8v
    reg8 0xf01f07
    if $r8v != 0x5c
      set $feed_misses = $feed_misses + 1
    else
      if $at_pd && $was_pd
        set $suspend_feeds = $suspend_feeds + 1
      end
    end
    set *(unsigned char *)0xf01f07 = 0
    if $at_pd && !$was_pd
      set $suspend_entries = $suspend_entries + 1
    else
      if $d33 != 1 && $loops_run > 0
        printf "no scanner pass in loop %d\n", $loops_run
      end
    end
    if $at_pd
      reg8 0xf02f44
      expect ($r8v&0x02) 0 EP1_not_armed_while_suspended
    end
    if $d33 == 1
      set $passes = $passes + 1
      if ($ier1 & 0x02) == 0
        set $passes_ok = 0
      end
    end
    host_poll
    irq 96
    reg8 0xf01105
    if $r8v & 0x02
      set *(unsigned char *)0xf01d33 = 0
      irq 9
    end
    if $bus_reset
      set *(unsigned char *)0xf02f52 = 0x04
      set $bus_reset = 0
    else
      set *(unsigned char *)0xf02f52 = $frames ? 0x08 : 0
    end
    set $n = $n + 1
    set $loops_run = $loops_run + 1
  end
end

# Idle scanner and USB controller: result bytes all ones, USB registers zero.
set $i = 0
while $i < 16
  set *(unsigned char *)(0xf01d10 + $i) = 0xff
  set $i = $i + 1
end
set $i = 0
while $i < 256
  set *(unsigned char *)(0xf02f00 + $i) = 0
  set $i = $i + 1
end
set *(unsigned char *)0xf01d33 = 0
# GCR16 bits 5 and 4 as stock reads an idle full-speed line, J.
set *(unsigned char *)0xf016e0 = 0x20

# ---- reset ----
expect $pc main entered_main
expect $sp 0x82bf0 stack_top
expect $gp &_SDA_BASE_ gp_is_SDA_BASE
expect ($psw&1) 0 GIE_clear_at_main
reg8 0xf02041
expect $r8v 0 GCTRL_IVTBAR
set $bad = 0
set $a = (unsigned int)&__data_start
set $l = (unsigned int)&__data_load
while $a < (unsigned int)&__data_end
  if *(unsigned int *)$a != *(unsigned int *)$l
    set $bad = $bad + 1
  end
  set $a = $a + 4
  set $l = $l + 4
end
expect $bad 0 data_copied_from_flash
set $bad = 0
set $a = (unsigned int)&__data_end
while $a < 0x83000
  if *(unsigned int *)$a != 0
    set $bad = $bad + 1
  end
  set $a = $a + 4
end
expect $bad 0 rest_of_DLM_zeroed
expect (it8252_usb_driver.send_keyboard!=0) 1 host_driver_in_data
delete

# ---- QMK startup: record the order and state of each step ----
set $seq = 1
set $spin_hits = 0
set $waits = 0
break *$spin_load
set $bp_spin = $bpnum
commands
  silent
  set $spin_hits = $spin_hits + 1
  if $spin_hits % 8 == 0
    irq 96
  end
  continue
end
break *$wait_load
set $bp_wait = $bpnum
commands
  silent
  irq 96
  continue
end
break it8252_board_init
set $bp_board = $bpnum
commands
  silent
  set $o_board = $seq++
  continue
end
break timer_init
set $bp_timer = $bpnum
commands
  silent
  set $o_timer = $seq++
  set $gie_at_timer = $psw & 1
  continue
end
break matrix_init
set $bp_matrix = $bpnum
commands
  silent
  set $o_matrix = $seq++
  set $gie_at_matrix = $psw & 1
  set $spt_at_matrix = it8252_spins_per_tick
  continue
end
break it8252_usb_init
set $bp_usb = $bpnum
commands
  silent
  set $o_usb = $seq++
  set $gie_at_usb = $psw & 1
  set $ier12_at_usb = *(unsigned char *)0xf01134
  set $t_at_usb = timer_count
  continue
end
break host_set_driver
set $bp_driver = $bpnum
commands
  silent
  set $o_driver = $seq++
  set $t_after_usb = timer_count
  set $driver_arg = $r0
  continue
end
break housekeeping_task
continue

expect $o_board 1 board_init_first
expect $o_timer 2 timer_init_second
expect $o_matrix 3 matrix_init_third
expect $o_usb 4 usb_init_after_matrix
expect $o_driver 5 host_driver_last
expect $gie_at_timer 0 GIE_off_before_timer_init
expect $gie_at_matrix 1 GIE_on_after_timer_init
expect ($spt_at_matrix!=0) 1 delay_calibrated_before_matrix_init
expect $gie_at_usb 1 GIE_on_at_usb_init
expect ($t_after_usb-$t_at_usb>=2) 1 usb_reset_waited_two_tick_edges
expect $driver_arg &it8252_usb_driver host_driver_is_it8252_usb_driver
printf "calibration: %d passes per tick over %d spin passes\n", it8252_spins_per_tick, $spin_hits
expect (it8252_spins_per_tick<=8&&it8252_spins_per_tick>=6) 1 spins_per_tick_matches_injected_ticks
reg8 0xf02fe0
expect $r8v 0 USB_core_reset_released
reg8 0xf02f50
expect $r8v 0x71 USB_connected_last
reg8 0xf02f53
expect $r8v 0x0d USB_interrupt_mask
reg8 0xf02f40
expect $r8v 0x01 EP0_enabled
reg8 0xf02f44
expect $r8v 0x00 EP1_disabled_until_configured
reg8 0xf02f54
expect $r8v 0x00 USB_address_0
reg8 0xf02f58
expect $r8v 0x01 stock_write_58
reg8 0xf02f76
expect $r8v 0x04 stock_write_76
reg8 0xf02f67
expect $r8v 0xf0 stock_write_67
reg8 0xf02f77
expect $r8v 0xf8 stock_write_77
reg8 0xf01105
expect $r8v 0x02 IRQ_9_enabled
reg8 0xf01134
expect $r8v 0x01 ISR12_cleared_by_tick
expect it8252_fault.count 0 no_unhandled_interrupt
# Keep the wait_ms() tick and the main-loop stop.
delete $bp_spin
delete $bp_board
delete $bp_timer
delete $bp_matrix
delete $bp_usb
delete $bp_driver
commands $bp_wait
end
break *suspend_power_down
set *(unsigned char *)0xf01f07 = 0

# The controller clears 0x52 bits written as 1; plain memory keeps them, so
# init's clearing write would read back as a bus reset on every pass.
set *(unsigned char *)0xf02f52 = 0

# wait_us() no longer needs a tick: with no tick delivered these return.
set $t0 = timer_count
call (void)wait_us(15)
call (void)wait_us(2500)
expect timer_count $t0 wait_us_without_ticks

# ---- scan handshake ----
# No pass before the first IRQ 9: the scanner has reported nothing yet.
loops 1
expect $passes 0 no_pass_before_IRQ_9
reg8 0xf01105
expect $r8v 0 IRQ_9_masked_by_its_handler
loops 1
expect $passes 1 pass_after_IRQ_9
expect $d33 0x01 pass_end_restarts_the_scanner
expect $ier1 0x02 IRQ_9_unmasked_after_the_pass
expect ($psw&1) 1 GIE_on_after_the_atomic_pass_end

# ---- the host configures the device ----
set var 'it8252_usb.c'::configuration = 1
set *(unsigned char *)0xf02f44 = 0x21
set $frames = 1
loops 5
expect $reports 0 no_report_while_idle

# ---- keys ----
echo E press A\n
down 7 2
loops 10
echo E release A\n
up 7 2
loops 10
echo E press B\n
down 1 6
loops 10
echo E release B\n
up 1 6
loops 10
echo E press F\n
down 7 6
loops 10
echo E release F\n
up 7 6
loops 10
echo E press Fn as Left Ctrl\n
down 0 1
loops 10
echo E release Fn\n
up 0 1
loops 10
echo E press Left Ctrl as Fn\n
down 1 12
loops 10
echo E press Q: transparent on the Fn layer\n
down 0 2
loops 10
echo E release Q\n
up 0 2
loops 10
echo E press F1 with Fn: F1\n
down 3 5
loops 10
echo E release F1\n
up 3 5
loops 10
echo E release Left Ctrl\n
up 1 12
loops 10
echo E press F1: brightness down\n
down 3 5
loops 10
echo E release F1\n
up 3 5
loops 10
echo E press F12: volume up\n
down 3 13
loops 10
echo E release F12\n
up 3 13
loops 10
echo E press Copilot as Right Option\n
down 0 12
loops 10
echo E release Copilot\n
up 0 12
loops 10
echo E press Win as Option\n
down 3 1
loops 10
echo E release Win\n
up 3 1
loops 10
echo E press Alt as Cmd\n
down 1 3
loops 10
echo E release Alt\n
up 1 3
loops 10
echo E press Delete\n
down 4 15
loops 10
echo E press Right: Delete released, neither sends\n
down 2 15
loops 10
echo E release Delete\n
up 4 15
loops 10
echo E release Right\n
up 2 15
loops 10
echo E press Right\n
down 2 15
loops 10
echo E release Right\n
up 2 15
loops 10
echo E press W\n
down 6 5
loops 10
echo E press E\n
down 2 4
loops 10
echo E release W\n
up 6 5
loops 10
echo E release E\n
up 2 4
loops 10

# ---- suspend and remote wakeup ----
# The transport suspends on the 9th tick without a SOF: the pass after the
# 9th stop with no SOF enters the suspend loop. W is held into the suspend
# and released during it; QMK sends that release after the wake.
echo E press W\n
down 6 5
loops 10
echo E host suspends the bus\n
set $frames = 0
loops 9
expect 'it8252_usb.c'::bus.suspended 0 not_suspended_8_ms_after_the_last_SOF
loops 2
expect 'it8252_usb.c'::bus.suspended 1 suspended_9_ms_after_the_last_SOF
expect $at_pd 1 QMK_in_the_suspend_loop
printf "E suspended: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E release W\n
up 6 5
loops 10
echo E press A without remote wakeup: no resume signalling\n
down 7 2
loops 20
expect $k_signals 0 no_K_without_remote_wakeup
expect 'it8252_usb.c'::bus.suspended 1 still_suspended
echo E release A\n
up 7 2
loops 10
echo E host enables remote wakeup\n
set var 'it8252_usb.c'::bus.remote_wakeup = 1
loops 20
expect $k_signals 0 no_K_without_a_key
echo E press A: wakes the host\n
down 7 2
loops 10
printf "E resume signalling: %d K, over %d tick edges\n", $k_signals, $k_ticks
expect ($k_ticks-1>=1&&$k_ticks<=15) 1 K_held_1_to_15_ms
reg8 0xf02f50
expect $r8v 0x71 connected_after_the_K
# The host drives its own resume for 20 ms, then frames start again.
loops 20
expect $k_signals 1 one_K_while_the_host_answers
expect 'it8252_usb.c'::bus.suspended 1 suspended_until_the_first_SOF
set $frames = 1
loops 2
expect 'it8252_usb.c'::bus.suspended 0 resumed_on_SOF
printf "E resumed: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E release A: the waking key sends nothing\n
up 7 2
loops 10
echo E press B\n
down 1 6
loops 10
echo E release B\n
up 1 6
loops 10

# ---- bus reset while suspended ----
# E is held through the suspend and the reset. QMK forgets it at the wake, as
# its ChibiOS port does, so it stays out of later reports.
echo E host disables remote wakeup\n
set var 'it8252_usb.c'::bus.remote_wakeup = 0
echo E press E\n
down 2 4
loops 10
echo E host suspends the bus\n
set $frames = 0
loops 11
expect 'it8252_usb.c'::bus.suspended 1 suspended_again
printf "E suspended: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E host resets the bus\n
set $bus_reset = 1
set $frames = 1
loops 2
expect 'it8252_usb.c'::bus.suspended 0 reset_ends_the_suspend
expect 'it8252_usb.c'::configuration 0 reset_unconfigures
expect 'it8252_usb.c'::bus.remote_wakeup 0 reset_clears_remote_wakeup
printf "E after the reset: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
set var 'it8252_usb.c'::configuration = 1
set *(unsigned char *)0xf02f44 = 0x21
set $toggle = 0
echo E press W\n
down 6 5
loops 10
echo E release W\n
up 6 5
loops 10
echo E release E: forgotten, nothing to send\n
up 2 4
loops 10
expect $k_signals 1 one_K_in_the_run

# Idle dimming as dim.h: half after 5 of its 61 s minutes without a key, off
# after 10, back on the next key. The clock jumps past each wait, then past
# each fade (2 s, 3 s, 0.5 s).
set var timer_count = timer_count + 305000
loops 2
set var timer_count = timer_count + 3000
loops 2
printf "E idle 5 minutes: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
set var timer_count = timer_count + 305000
loops 2
set var timer_count = timer_count + 4000
loops 2
printf "E idle 10 minutes: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E press A\n
down 7 2
loops 10
set var timer_count = timer_count + 600
loops 2
printf "E after a key: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E release A\n
up 7 2
loops 10
# The Kana LED, set by the host for touchpad input, brings it back the same way.
set var timer_count = timer_count + 610000
loops 2
set var timer_count = timer_count + 4000
loops 2
printf "E idle 10 minutes: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E host sets Kana\n
set var 'usb_device_state.c'::usb_device_state.leds = 0x10
loops 2
set var timer_count = timer_count + 600
loops 2
printf "E after Kana: backlight %02x %02x %02x\n", *(unsigned char *)0xf01802, *(unsigned char *)0xf01803, *(unsigned char *)0xf01804
echo E host clears Kana\n
set var 'usb_device_state.c'::usb_device_state.leds = 0
loops 2

# Backlight as asus_proart_p16.c sets it up from stock's 0x9466.
reg8 0xf01610
expect $r8v 0 GPA0_PWM
reg8 0xf01612
expect $r8v 0 GPA2_PWM
reg8 0xf0180c
expect ($r8v&0x3f) 0x15 PWM0_2_group_1
reg8 0xf01841
expect $r8v 0xff CTR1_cycle_0xff
reg8 0xf01823
expect ($r8v&0x02) 0x02 PWM_counter_on
reg8 0xf01802
expect $r8v 0x6e DCR0_full
reg8 0xf01803
expect $r8v 0x6e DCR1_full
reg8 0xf01804
expect $r8v 0x6e DCR2_full
reg8 0xf01603
expect ($r8v&0x20) 0x20 GPC5_high
expect it8252_fault.count 0 no_unhandled_interrupt_at_end
expect $passes $loops_run-1-$suspend_entries one_pass_per_main_loop_pass
expect $suspend_entries 2 two_suspends
expect $passes_ok 1 IRQ_9_unmasked_after_every_pass
expect 'it8252_usb.c'::ep1.count 0 EP1_queue_drained
expect $d33 0x01 scanner_restarted_in_the_last_pass
expect $feed_misses 0 watchdog_fed_every_main_and_suspend_loop_pass
expect ($suspend_feeds>=20) 1 watchdog_fed_by_the_suspend_loop
printf "WDT fed: suspend-loop passes %d\n", $suspend_feeds
printf "SIM checks=%d fails=%d reports=%d t=%d\n", $checks, $fails, $reports, timer_count
