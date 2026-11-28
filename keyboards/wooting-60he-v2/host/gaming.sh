# shellcheck shell=bash
# Sets the QMK firmware's gaming mode, which turns on Rappy Snappy on A and D.
# `on` and `off` record the mode for the session and send it to the keyboard;
# `sync` resends the recorded mode, for a keyboard that was just plugged in.
state="${XDG_RUNTIME_DIR:?}/wooting-60he-v2-gaming"

case "${1:-}" in
on | off) echo "$1" >"$state" ;;
sync) ;;
*)
  echo "usage: wooting-60he-v2-gaming on|off|sync" >&2
  exit 2
  ;;
esac

mode=off
[ -r "$state" ] && read -r mode <"$state"

# Only the QMK build's gaming interface: its IDs, and a report descriptor that
# opens with its vendor usage page 0xFF57. The keyboard interface and the
# stock firmware never match.
for sys in /sys/class/hidraw/hidraw*; do
  [ -e "$sys" ] || continue
  grep -qx 'HID_ID=0003:0000FEED:000060E2' "$sys/device/uevent" || continue
  [ "$(od -An -tx1 -N5 "$sys/device/report_descriptor" | tr -d ' \n')" = 0657ff0901 ] || continue
  # Report number 0, then the mode byte, in one write.
  if [ "$mode" = on ]; then
    printf '\000\001' >"/dev/${sys##*/}"
  else
    printf '\000\000' >"/dev/${sys##*/}"
  fi
done
