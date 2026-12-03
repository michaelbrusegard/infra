# One gate scenario ($scn, see scene in lib.gdb) from the vector page to
# either the recovery entry or QMK's main.
first_boot
run_gate
if $pc == 0x1e000
  echo OUTCOME recovery\n
  check_handoff
  expect_wdt_recovery
  reg8 0xf01806
  expect $r8v 0x11 crumb_1_chord_in_the_window
else
  echo OUTCOME qmk\n
  check_qmk_start
  reg8 0xf020ff
  expect $r8v 0 no_handoff_marker
  expect $passes 1000 one_poll_per_ms_for_1000_ms
  expect $last_ms 999 window_ends_after_999_ms
  print_wdt gate
end
print_crumbs
printf "PASSES %d REPORTED %d LAST %d\n", $passes, $reported, $last_ms
