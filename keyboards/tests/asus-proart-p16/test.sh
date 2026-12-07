#!/usr/bin/env bash
# Offline checks of the ASUS ProArt P16 firmware, run from its QMK build tree
# with the Andes toolchain on PATH: the USB transport against a register
# model on the host, the linked slot-B ELF's structure, every gate scenario
# and watchdog path in nds32le-elf-run, QMK's key transcript behind the gate,
# and the flash tool against a synthetic chip.
# Usage: test.sh ELF OBJ_DIR QMK_DIR FLASH_PY
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
elf=$1
obj=$2
qmk=$3
flash=$4
map=${elf%.elf}.map
work=$(mktemp -d)
dis=$work/firmware.dis
nds32le-elf-objdump -d -z "$elf" >"$dis"

fails=0
pass() { echo "ok   $1"; }
fail() {
  echo "FAIL $1" >&2
  fails=$((fails + 1))
}
check() {
  local name=$1
  shift
  if "$@"; then pass "$name"; else fail "$name"; fi
}
refute() {
  local name=$1
  shift
  if "$@"; then fail "$name"; else pass "$name"; fi
}
same() {
  if [[ $2 == "$3" ]]; then
    pass "$1"
  else
    fail "$1"
    printf '     got  %s\n     want %s\n' "$2" "$3" >&2
  fi
}
sym() { nds32le-elf-nm "$elf" | awk -v s="$1" '$3 == s { print "0x" $1 }'; }
in_dis() { grep -qE "$1" "$dis"; }
function_dis() { sed -n "/<$1>:/,/^$/p" "$dis"; }

# The transport on the host, against usb_model.c, with QMK's own descriptors.
usb_flags=(-std=gnu11 -fshort-wchar -include "$here/usb_config.h" -I"$qmk/tmk_core/protocol/it8252" -I"$here/stub"
  -I"$qmk/tmk_core/protocol" -I"$qmk/tmk_core/protocol/chibios/lufa_utils" -I"$qmk" -I"$qmk/quantum" -I"$qmk/platforms")
for src in usb_descriptor usb_device_state; do
  cc "${usb_flags[@]}" -c "$qmk/tmk_core/protocol/$src.c" -o "$work/$src.o"
done
# QMK's timer.h writes "fast_timer_t inline", which -Wextra rejects.
cc "${usb_flags[@]}" -Wall -Wextra -Werror -Wno-old-style-declaration -DIT8252_USB_TEST \
  "$qmk/tmk_core/protocol/it8252/it8252_usb.c" "$here/test_usb.c" "$here/usb_model.c" \
  "$work/usb_descriptor.o" "$work/usb_device_state.o" -o "$work/test_usb"
if "$work/test_usb" >"$work/usb.log" 2>&1; then
  pass "USB transport against the register model"
else
  fail "USB transport against the register model"
  tail -20 "$work/usb.log" >&2
fi

# ELF header and runtime: no newlib, libgloss, libgcc or libm member linked.
header=$(nds32le-elf-readelf -h "$elf")
same "little-endian ELF32" "$(grep -E '^ +(Class|Data):' <<<"$header" | awk '{ print $2 }' | tr '\n' ' ')" "ELF32 2's "
check "Andes Star v3.0m, 16REG" grep -qE "Flags:.*Andes Star v3.0m.*16REG" <<<"$header"
refute "no EX9, IFC, PERF or STR flag" grep -qE "Flags:.*(EX9|IFC|PERF|STR)" <<<"$header"
check "entry 0x20400" grep -qE "Entry point address: +0x20400$" <<<"$header"
refute "no archive member linked" grep -q "Archive member included" "$map"
# send_string.c always builds and names rand and __ctype_ptr__; --gc-sections
# drops every section that uses them, and ld would fail on a kept reference.
same "undefined symbols only send_string.c's dropped rand, __ctype_ptr__" \
  "$(nds32le-elf-nm -u "$elf" | awk '{ print $2 }' | sort | tr '\n' ' ')" "__ctype_ptr__ rand "
refute "nothing in the image refers to them" in_dis "<(rand|__ctype_ptr__)"
refute "no libc, simulator or register-model symbols" grep -qE \
  " (_exit|exit|_write|write|_sbrk|_start|__libc_[a-z_]+|_impure_ptr|printf|puts|it8252_usb_read|it8252_usb_write|usb_model_[a-z_]+|nds32_sim_[a-z_]+)$" \
  <(nds32le-elf-nm "$elf")

# USB descriptors as QMK lays out KEYBOARD_SHARED_EP with EXTRAKEY_ENABLE: one
# boot keyboard interface, one 32-byte interrupt IN endpoint 0x81 at 4 ms, and
# a 122-byte report descriptor with keyboard ID 1, system ID 3, consumer ID 4.
ro=$(nds32le-elf-readelf -SW "$elf" | sed -n 's/.* \.rodata *PROGBITS *\([0-9a-f]*\) .*/\1/p')
nds32le-elf-objcopy -O binary --only-section=.rodata "$elf" "$work/rodata.bin"
rodata() {
  nds32le-elf-nm -S "$elf" | awk -v s="$1" '$4 == s { print $1, $2 }' | {
    read -r a n
    od -An -tx1 -v -j $((0x$a - 0x$ro)) -N $((0x$n)) "$work/rodata.bin"
  } | tr -s ' \n' ' ' | sed 's/^ //; s/ $//'
}
same "device descriptor: FEED:1606, version 1.00" "$(rodata DeviceDescriptor)" "12 01 00 02 00 00 00 40 ed fe 06 16 00 01 01 02 00 01"
check "product string: ProArt P16 Keyboard" grep -qx "ProArt P16 Keyboard" <(strings -el "$work/rodata.bin")
check "manufacturer string: ASUS" grep -qx "ASUS" <(strings -el "$work/rodata.bin")
same "configuration descriptor: one boot keyboard interface, 122-byte report descriptor, EP 0x81 interrupt IN, 32 bytes, 4 ms" \
  "$(rodata ConfigurationDescriptor)" "09 02 22 00 01 01 00 a0 fa 09 04 00 00 01 03 01 01 00 09 21 11 01 00 01 22 7a 00 07 05 81 03 20 00 04"
# Report IDs from the report descriptor's short items: prefix 0x85 is Report ID.
same "report descriptor: 122 bytes, report IDs 1 (keyboard), 3 (system), 4 (consumer)" \
  "$(rodata SharedReport | awk '{ for (i = 1; i <= NF; i += 1 + n) { p = strtonum("0x" $i); n = p % 4 == 3 ? 4 : p % 4; if (p == 0x85) printf "%d ", strtonum("0x" $(i + 1)) } print NF }')" \
  "1 3 4 122"
symbols=$(nds32le-elf-nm "$elf")
refute "no KeyboardReport: the keyboard is on the shared interface" grep -qE " KeyboardReport$" <<<"$symbols"
same "consumer and system senders linked" "$(grep -cE " (host_consumer_send|host_system_send)$" <<<"$symbols")" 2
refute "no mouse or NKRO senders" grep -qE " (host_mouse_send|send_nkro_report)$" <<<"$symbols"

# Layout: loadable bytes only from 0x20400 in slot B and in the vector page
# before its signature area; RAM below the stock stack top.
same "_reset at 0x20400" "$(sym _reset)" 0x00020400
same "vectors execute at 0" "$(sym __vectors)" 0x00000000
same "sections inside slot B, vector page and DLM below 0x82bf0" "$(nds32le-elf-objdump -h "$elf" | awk '
  /^ *[0-9]+ / { name=$2; size=strtonum("0x"$3); vma=strtonum("0x"$4); lma=strtonum("0x"$5); getline; flags=$0
    if (flags !~ /ALLOC/ || size == 0) next
    load = flags ~ /LOAD/
    if (name == ".vectors") { if (vma != 0 || lma != 0x31400 || size > 0x80) print "bad vectors" }
    else if (vma >= 0x80000) {
      if (vma + size > 0x82bf0) print "RAM past stack top: " name
      if (load && (lma < 0x20400 || lma % 4 || lma + size > 0x31400)) print "bad load address: " name
    } else if (vma < 0x20400 || vma + size > 0x31400 || lma != vma) print "outside slot B: " name
  }')" ""
same "no LOAD bytes outside 0x20400-0x313ff and 0x31400-0x3147f" "$(nds32le-elf-readelf -lW "$elf" | awk '$1 == "LOAD" && strtonum($5) > 0 {
  p = strtonum($4); e = p + strtonum($5)
  if (!((p >= 0x20400 && e <= 0x31400) || (p >= 0x31400 && e <= 0x31480))) print }')" ""
room=$(($(sym __stack_top) - $(sym __bss_end)))
flash_end=$(($(sym __data_load) + $(sym __data_end) - $(sym __data_start)))
printf '     flash 0x20400-0x%x (%d B of 0x11000), DLM .data+.bss to %s, %d B for the stack\n' \
  "$flash_end" $((flash_end - 0x20400)) "$(sym __bss_end)" "$room"

# Vectors and reset. Stock slot B's vector page starts 48 01 02 00.
vectors=$(function_dis __vectors)
check "vector 0: 48 01 02 00 j 20400 <_reset>" grep -qE "^ +0:\s+48 01 02 00 \s+j 20400 <_reset>" <<<"$vectors"
check "vector 10 (HW1): __irq_intc" grep -qE "^ +28:.*<__irq_intc>" <<<"$vectors"
same "25 vector entries" "$(grep -cE "^ +[0-9a-f]+:\s+48 " <<<"$vectors")" 25
check "reset starts setgie.d" in_dis "^ +20400:\s+64 02 00 43 .*setgie.d"
check "then dsb" in_dis "^ +20404:\s+64 00 00 08 .*dsb"
check "HW1 entry returns with iret 64 00 00 04, stock's encoding" grep -qE ":\s+64 00 00 04 \s+iret$" <(function_dis __irq_intc)
refute "no r11-r14, r16-r27" in_dis "[$]r(1[1-46-9]|2[0-7])\b"
refute "no d0/d1 accumulator use (the HW1 entry does not save them)" in_dis "[$]d[01]|mult64|mulr64|madd64|msub64|mtusr|mfusr"
refute "no syscall, break or trap" in_dis '\s(syscall|break|break16|trap|teqz|tnez)\b'

# Interrupts: GIE goes on only in it8252_tick_start, and the scan pass end
# (INTC enable read-modify-write) runs with GIE off.
same "setgie.e only in it8252_tick_start, matrix_scan's restore and it8252_idle's" \
  "$(awk '/^[0-9a-f]+ <.*>:$/ { fn = $2 } /\tsetgie.e/ { print fn }' "$dis" | sort -u | tr '\n' ' ')" "<it8252_idle>: <it8252_tick_start>: <matrix_scan>: "
check "it8252_idle dozes: power mode 0 to 0xf01e03, then standby wake_grant" awk '/<it8252_idle>:/ { f = 1 } f && /standby\s+wake_grant/ { ok = 1 } f && /^$/ { exit } END { exit !ok }' "$dis"
same "it8252_kbs_pass_end called once" "$(grep -c "jal.*<it8252_kbs_pass_end>" "$dis")" 1
check "from matrix_scan, between setgie.d and setgie.e" awk '/setgie.d/ { d = 1 } /<it8252_kbs_pass_end>/ { if (d && !e) ok = 1 } /setgie.e/ { e = 1 } END { exit !ok }' \
  <(function_dis matrix_scan)

# Live call paths. QMK reaches the transport through host_driver_t, which only
# ever holds it8252_usb_driver: its first two members and its fifth,
# send_extra, are the targets of the four indirect calls in host.c.
nds32le-elf-objcopy -O binary --only-section=.data "$elf" "$work/data.bin"
driver=$(($(sym it8252_usb_driver) - $(sym __data_start)))
word() { od -An -tx4 -j $(($1)) -N4 --endian=little "$work/data.bin" | tr -d ' '; }
fn_at() { awk -v a="$1" '$1 == a && $2 ~ /[tT]/ { print $3 }' <<<"$symbols" | head -1; }
leds=$(fn_at "$(word $driver)")
sendk=$(fn_at "$(word $((driver + 4)))")
sende=$(fn_at "$(word $((driver + 16)))")
same "it8252_usb_driver = {keyboard_leds, send_keyboard, _, _, send_extra} in the .data image" "$leds $sendk $sende" "keyboard_leds send_keyboard send_extra"
same "host_set_driver called once" "$(grep -c "jal.*<host_set_driver>" "$dis")" 1
check "from protocol_post_init" grep -q "<host_set_driver>" <(function_dis protocol_post_init)
if calls=$(perl "$here/calls.pl" "$dis" "host_keyboard_send=>$sendk" "host_keyboard_leds=>$leds" \
  "host_consumer_send=>$sende" "host_system_send=>$sende" -- \
  '_reset>it8252_gate' 'it8252_gate>it8252_board_init' 'it8252_gate>it8252_recovery_handoff' \
  '_reset>main' 'main>platform_setup' 'platform_setup>it8252_board_init' 'main>keyboard_init' \
  'keyboard_init>timer_init' 'timer_init>it8252_tick_start' 'keyboard_init>matrix_init' \
  'main>protocol_post_init' 'protocol_post_init>it8252_usb_init' 'protocol_post_init>host_set_driver' \
  'it8252_usb_init>wait_ms' 'main>protocol_pre_task' 'protocol_pre_task>it8252_usb_task' \
  'main>protocol_post_task' 'protocol_post_task>it8252_usb_task' 'it8252_usb_task>get_usb_descriptor' \
  'it8252_usb_task>wait_us' 'it8252_usb_task>ep1_task' 'main>protocol_keyboard_task' \
  'protocol_keyboard_task>keyboard_task' 'keyboard_task>matrix_scan' 'matrix_scan>it8252_kbs_pass_begin' \
  'matrix_scan>matrix_scan_custom' 'matrix_scan>it8252_kbs_pass_end' 'matrix_scan>debounce' \
  'matrix_scan>matrix_scan_kb' 'matrix_scan_kb>bootloader_jump' 'bootloader_jump>it8252_recovery_handoff' \
  'keyboard_task>action_exec' 'send_6kro_report>host_keyboard_send' 'host_keyboard_send>send_keyboard' \
  'send_keyboard>ep1_queue.part.1' 'ep1_queue.part.1>ep1_task' 'register_code>host_consumer_send' \
  'host_consumer_send>send_extra' 'send_extra>ep1_queue.part.1' \
  'keyboard_task>led_task' 'led_task>led_set' 'led_set>led_update_kb' 'led_update_kb>set_activity_timestamps' \
  'it8252_usb_task>usb_device_state_set_suspend' 'it8252_usb_task>usb_device_state_set_resume' \
  'protocol_pre_task>it8252_usb_suspended' 'protocol_pre_task>suspend_power_down' \
  'suspend_power_down>suspend_power_down_quantum' 'suspend_power_down_quantum>suspend_power_down_kb' \
  'protocol_pre_task>suspend_wakeup_condition' 'suspend_wakeup_condition>matrix_scan' \
  'protocol_pre_task>it8252_usb_wakeup_host' 'it8252_usb_wakeup_host>wait_ms' \
  'protocol_pre_task>suspend_wakeup_init' 'suspend_wakeup_init>suspend_wakeup_init_quantum' \
  'suspend_wakeup_init_quantum>suspend_wakeup_init_kb' \
  '__irq_intc>it8252_irq_dispatch' 'it8252_irq_dispatch>it8252_tick_isr' 2>&1); then
  pass "live call paths from _reset and __irq_intc ($(grep -c '^ok' <<<"$calls") edges)"
else
  fail "live call paths from _reset and __irq_intc"
  grep FAIL <<<"$calls" >&2
fi

# Stack: no dynamic frame in any linked function, and the worst case fits.
linked=$(awk '/^[0-9a-f]+ <.*>:$/ { gsub(/[<>:]/, "", $2); print $2 }' "$dis" | sort -u)
same "every linked frame static" "$(find "$obj" -name '*.su' -exec cat {} + |
  awk -F'\t' '$3 != "static" { n = split($1, p, ":"); print p[n] }' | sort -u | comm -12 - <(echo "$linked"))" ""
if stack=$(perl "$here/stack.pl" --call "host_keyboard_leds=$leds" --call "host_keyboard_send=$sendk" \
  --call "host_consumer_send=$sende" --call "host_system_send=$sende" "$dis" 2>&1); then
  pass "stack bounded: no recursion, unknown indirect transfer or dynamic frame"
else
  fail "stack bounded: no recursion, unknown indirect transfer or dynamic frame"
fi
awk '{ print "     " $0 }' <<<"$stack"
need=$(awk '/^total:/ { print $2 }' <<<"$stack")
check "worst-case stack ${need:-?} B fits in $room B" test "${need:-1000000}" -le "$room"

# The simulator runs. The gate loop's first instruction is the target of the
# backward branch that closes it; the others are the WNCKR store in the
# handoff's delay loop and the timer_count loads in spin() and wait_ms().
gate_loop=$(awk '/<it8252_gate>:/ { f = 1; next } f && /^$/ { exit }
  f && /\tbne / { a = strtonum("0x" gensub(/[ :]/, "", "g", $1)); n = split($(NF - 1), o, ","); t = strtonum("0x" o[n]); if (t < a) loop = t }
  END { printf "0x%x", loop }' "$dis")
wnckr=$(awk '/<stock_delay_ms>:/ { f = 1 } f && /\tsbi333/ { sub(":", "", $1); print "0x" $1; exit }' "$dis")
spin=$(awk '/<spin>:/ { f = 1 } f && /lwi.gp/ { sub(":", "", $1); print "0x" $1; exit }' "$dis")
waitl=$(awk '/<wait_ms>:/ { f = 1 } f && /lwi.gp/ { if (++n == 2) { sub(":", "", $1); print "0x" $1; exit } }' "$dis")
for v in gate_loop wnckr spin waitl; do
  [[ ${!v} =~ ^0x[0-9a-f]+$ && ${!v} != 0x0 ]] || {
    echo "could not find $v" >&2
    exit 1
  }
done

logs=$work/logs
mkdir -p "$logs"
sim() {
  local name=$1 f
  shift
  local args=()
  for f in "$@"; do
    case $f in
    *.gdb) args+=(-x "$here/$f") ;;
    *) args+=(-ex "$f") ;;
    esac
  done
  timeout 1200 nds32le-elf-gdb -nx -batch -ex "set \$gate_loop = $gate_loop" -ex "set \$wnckr_store = $wnckr" \
    -ex "set \$spin_load = $spin" -ex "set \$wait_load = $waitl" -x "$here/lib.gdb" \
    "${args[@]}" -x "$here/totals.gdb" "$elf" >"$logs/$name.log" 2>&1 || true
}

for s in $(seq 1 15); do sim "scenario-$s" "set \$scn = $s" scenario.gdb & done
sim fault fault.gdb &
sim fault-early fault-early.gdb &
sim hung hung.gdb &
sim running running.gdb &
# QMK starts after scenario 2, nothing pressed in the window.
idle=2
sim bootkeys "set \$scn = $idle" scenario.gdb totals.gdb sim.gdb bootkeys.gdb &
sim qmk "set \$scn = $idle" scenario.gdb totals.gdb sim.gdb qmk-after.gdb &
wait

# Every GATE line clean: sim.gdb restarts the counters, so the QMK runs print one before it.
clean() {
  grep -qE "^GATE checks=[1-9][0-9]* fails=0$" "$logs/$1.log" &&
    ! grep -E "^GATE" "$logs/$1.log" | grep -qv " fails=0$" &&
    ! grep -qE "^FAIL|^Error|error:" "$logs/$1.log"
}
outcome() { sed -n 's/^OUTCOME //p' "$logs/$1.log"; }
crumbs() { sed -n 's/^CRUMBS //p' "$logs/$1.log" | tail -1; }
sim_clean() { clean "$1" && grep -qE "^SIM checks=[0-9]+ fails=0 " "$logs/$1.log"; }

declare -A want=([1]=recovery [6]=recovery [9]=recovery [12]=recovery [14]=recovery [15]=recovery)
declare -A why=([1]="Delete, then Right, in the window" [2]="nothing pressed" [3]="Delete alone" [4]="Right alone"
  [5]="the chord just after the window" [6]="the chord in the window's last 50 ms" [7]="scanner never reports"
  [8]="scanner never reports, bytes show the chord" [9]="stale chord with a ready bit the restart can't clear"
  [10]="stale Q with a ready bit the restart can't clear" [11]="Delete, released, then Right"
  [12]="the chord reported through 0xF01D33 bit 2" [13]="the chord held from reset, never reported"
  [14]="Delete held from reset, Right pressed" [15]="the chord with A also down")
for s in $(seq 1 15); do
  w=${want[$s]:-qmk}
  check "scenario $s (${why[$s]}): checks pass" clean "scenario-$s"
  same "scenario $s (${why[$s]}): $w" "$(outcome "scenario-$s")" "$w"
done
same "breadcrumbs, the chord: gate ran, reason 1, 2 reports, 2 with Delete, 1 with Right" "$(crumbs scenario-1)" "a6 11 02 02 01"
same "breadcrumbs, nothing pressed: QMK started, no report" "$(crumbs scenario-2)" "a6 20 00 00 00"
check "fault in the gate: recorded, 600 s watchdog, then recovery" clean fault
check "fault at slot B's first instruction: 600 s watchdog, recovery" clean fault-early
check "QMK hung in calibration, unfed: watchdog reset, gate, QMK; again with the chord: recovery" clean hung
check "QMK running, fed every pass: watchdog reset, gate, QMK; again with the chord: recovery" clean running
check "QMK: Delete + Right held 2 s enters recovery through the 600 s watchdog; Delete alone or a 1.5 s hold doesn't" sim_clean bootkeys
check "  the hold was measured" grep -q "^BOOTKEYS" "$logs/bootkeys.log"
check "QMK behind the gate: simulator checks, watchdog fed every pass and in the suspend loop" sim_clean qmk
check "QMK behind the gate: key transcript matches expected.txt" diff -u "$here/expected.txt" <(grep -E "^(E|R) " "$logs/qmk.log")
grep -hE '^(SIM|WDT|BOOTKEYS|calibration)' "$logs/qmk.log" "$logs/bootkeys.log" "$logs/running.log" | sort -u | awk '{ print "     " $0 }'

check "flash tool against a synthetic chip" python3 -I "$here/test_flash.py" "$flash" "$elf"

if ((fails)); then
  for log in "$logs"/*.log; do
    if grep -qE "^FAIL|fails=[1-9]|^Error|error:" "$log"; then
      echo "--- $log" >&2
      grep -E "^FAIL|fails=|^Error|error:" "$log" | head -20 >&2
    fi
  done
  echo "$fails check(s) failed" >&2
  exit 1
fi
echo "all checks passed"
