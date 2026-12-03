# After sim.gdb ran QMK behind the gate, feeding checked
# there each pass: the watchdog setup is still QMK's 4 s as the gate left it.
expect_wdt_setup 0x80
print_wdt after-qmk
printf "GATE checks=%d fails=%d\n", $checks, $fails
