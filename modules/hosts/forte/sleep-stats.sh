# shellcheck shell=bash
# A systemd-sleep hook: logs one `sleep-stats` line after each resume.
# SLEEP_STATS_ROOT points every path at a fake tree for testing.
root=${SLEEP_STATS_ROOT:-}
state=$root/run/sleep-stats
power=$root/sys/power

# Only kernel files are read: battery and charger reads go through the EC,
# which can hang, and systemd waits for this hook. Battery drain comes from
# UPower's history afterwards instead. A missing value is a dash.
value() {
  local v
  v=$(cat "$1" 2>/dev/null) || :
  echo "${v:--}"
}

snapshot() {
  local uptime
  read -r uptime _ <"$root/proc/uptime"
  echo "$uptime $(value "$power/suspend_stats/success")"
}

case "${1:-}" in
pre)
  snapshot >"$state"
  ;;
post)
  [ -r "$state" ] || exit 0
  read -r before <"$state"
  rm -f "$state"
  irq=$(value "$power/pm_wakeup_irq")
  irqName=$(awk -v irq="$irq:" 'NR == 1 { cpus = NF } $1 == irq { for (i = cpus + 2; i <= NF; i++) printf " %s", $i }' "$root/proc/interrupts" 2>/dev/null) || :
  echo "$before $(snapshot) $(value "$power/suspend_stats/last_hw_sleep")" | awk \
    -v action="${2:-}" -v phase="${SYSTEMD_SLEEP_ACTION:-}" -v irq="$irq$irqName" '
      {
        seconds = $3 - $1
        # last_hw_sleep only belongs to this sleep if the success count moved.
        hw = "-"
        kind = phase != "" ? phase : action
        if (kind !~ /hibernate/ && $2 != "-" && $4 > $2 && $5 != "-" && seconds > 0)
          hw = sprintf("%.1f%%", $5 / 1e6 / seconds * 100)
        printf "action=%s phase=%s duration=%.0fs hw_sleep=%s wake_irq=%s\n", action, phase, seconds, hw, irq
      }' | systemd-cat -t sleep-stats
  ;;
esac
