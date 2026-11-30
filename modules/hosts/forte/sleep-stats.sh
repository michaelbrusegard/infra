# shellcheck shell=bash
# A systemd-sleep hook: logs one `sleep-stats` line after each resume.
# SLEEP_STATS_ROOT points every path at a fake tree for testing.
root=${SLEEP_STATS_ROOT:-}
state=$root/run/sleep-stats
battery=$root/sys/class/power_supply/BAT1
power=$root/sys/power

# The EC can stop answering battery reads, so a read never holds up sleep,
# and a missing value is a dash so the fields keep their places.
value() {
  local v
  v=$(timeout 2 cat "$1" 2>/dev/null) || :
  echo "${v:--}"
}

# BAT1 reports charge, not energy; the share of a full charge is the same.
snapshot() {
  local uptime
  read -r uptime _ <"$root/proc/uptime"
  echo "$uptime $(value "$battery/charge_now") $(value "$battery/charge_full") $(value "$root/sys/class/power_supply/ACAD/online") $(value "$power/suspend_stats/success")"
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
        seconds = $6 - $1
        # last_hw_sleep only belongs to this sleep if the success count moved.
        hw = "-"
        if (phase ~ /^suspend/ && $5 != "-" && $10 > $5 && $11 != "-" && seconds > 0)
          hw = sprintf("%.1f%%", $11 / 1e6 / seconds * 100)
        drain = "-"
        if ($4 == 1 || $9 == 1)
          drain = "on-ac"
        else if ($2 != "-" && $7 != "-" && $3 > 0 && seconds >= 300)
          drain = sprintf("%.2f%%/h", ($2 - $7) / $3 * 100 / (seconds / 3600))
        printf "action=%s phase=%s duration=%.0fs hw_sleep=%s drain=%s wake_irq=%s\n", action, phase, seconds, hw, drain, irq
      }' | systemd-cat -t sleep-stats
  ;;
esac
