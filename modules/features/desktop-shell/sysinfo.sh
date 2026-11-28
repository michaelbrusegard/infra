# shellcheck shell=bash
# Prints one line every two seconds:
# cpu-total cpu-idle mem-total-kb mem-available-kb temp-millideg gpu-busy-percent rx-bytes tx-bytes
# The GPU figure comes from amdgpu's counter, so a sleeping discrete GPU is never woken.

temperature() {
  for hwmon in /sys/class/hwmon/hwmon*; do
    case "$(cat "$hwmon/name" 2>/dev/null)" in
    k10temp | coretemp | zenpower)
      cat "$hwmon/temp1_input" 2>/dev/null || echo 0
      return
      ;;
    esac
  done
  cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0
}

gpu() {
  for busy in /sys/class/drm/card*/device/gpu_busy_percent; do
    if [ -r "$busy" ]; then
      # Reading it fails while the GPU is runtime-suspended.
      cat "$busy" 2>/dev/null || echo -1
      return
    fi
  done
  echo -1
}

while :; do
  read -r _ user nice system idle iowait irq softirq steal _ </proc/stat
  total=$((user + nice + system + idle + iowait + irq + softirq + steal))
  memory=$(awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { print t, a }' /proc/meminfo)
  network=$(sed 's/:/ /' /proc/net/dev | awk 'NR > 2 && $1 !~ /^(lo|veth|docker|br-|virbr|cni|flannel)/ { rx += $2; tx += $10 } END { print rx + 0, tx + 0 }')
  echo "$total $((idle + iowait)) $memory $(temperature) $(gpu) $network"
  sleep 2
done
