# shellcheck shell=bash
# Takes the place of systemd's own suspend-then-hibernate, which ignores a
# failing hook, so nothing could stop it from hibernating on a dead EC.
# Usage: DELAY_SECONDS SYSTEMD_SLEEP EC_CHECK
# SLEEP_ROOT points every path at a fake tree for testing.
root=${SLEEP_ROOT:-}
alarm=$root/sys/class/rtc/rtc0/wakealarm
delay=$1
systemdSleep=$2
ecCheck=$3

uptime_seconds() {
  local uptime
  read -r uptime _ <"$root/proc/uptime"
  echo "${uptime%%.*}"
}

set_alarm() {
  { echo "$1" >"$alarm"; } 2>/dev/null
}

# The session stays frozen from the first suspend to the last wake, as with
# systemd's own, so nothing runs in the short wake before hibernating. The
# unit thaws it.
systemctl freeze user.slice || echo "Could not freeze the session." >&2
export SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=0

trap 'set_alarm 0 || :' EXIT

while :; do
  # The kernel refuses a new alarm while another is set.
  if set_alarm 0 && set_alarm "+$delay"; then
    armed=1
  else
    armed=0
    echo "Could not set the wake alarm; suspending without hibernating later." >&2
  fi

  start=$(uptime_seconds)
  "$systemdSleep" suspend
  slept=$(($(uptime_seconds) - start))

  # Any other moment is someone waking the laptop, also when the alarm never
  # came and they open it hours later.
  if ((!armed || slept < delay - 5 || slept > delay + 60)); then
    exit 0
  fi

  if ! "$ecCheck"; then
    echo "Suspending again." >&2
  elif [[ $(cat "$root/sys/class/power_supply/ACAD/online") == 1 ]]; then
    echo "On the charger; suspending again."
  elif "$systemdSleep" hibernate; then
    exit 0
  else
    echo "Hibernation failed; suspending again." >&2
  fi
done
