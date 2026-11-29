# shellcheck shell=bash
# With no argument: one JSON object every two seconds with the raw counters
# the bar turns into rates. CPU ticks overall and per core, memory and swap,
# CPU and integrated GPU temperatures, the integrated GPU's load, fans,
# network bytes, the load average and, every thirty seconds, disk use. The
# discrete NVIDIA GPU is only asked whether it is asleep, which never wakes it.
#
# With `processes`: the busiest programs by CPU and by memory every two
# seconds, summed over their processes. The bar runs this only while its
# detail view is open.

hwmon() {
  for dir in /sys/class/hwmon/hwmon*; do
    if [ "$(cat "$dir/name" 2>/dev/null)" = "$1" ]; then
      echo "$dir"
      return
    fi
  done
}

read_or() {
  cat "$1" 2>/dev/null || echo "$2"
}

processes() {
  local snapshot
  snapshot=$(mktemp)
  trap 'rm -f "$snapshot"' EXIT
  while :; do
    awk -v hz="$(getconf CLK_TCK)" -v page="$(getconf PAGESIZE)" -v interval=2 -v snapshot="$snapshot" '
      BEGIN {
        while ((getline line < snapshot) > 0) {
          split(line, f, " ")
          before[f[1]] = f[2]
        }
        close(snapshot)
        printf "" > snapshot
      }
      FNR == 1 {
        open = index($0, "(")
        shut = 0
        for (i = length($0); i > open; i--) if (substr($0, i, 1) == ")") { shut = i; break }
        if (!open || !shut) next
        pid = substr($0, 1, open - 2)
        name = substr($0, open + 1, shut - open - 1)
        gsub(/["\\]/, "", name)
        split(substr($0, shut + 2), f, " ")
        used = f[12] + f[13]
        print pid, used >> snapshot
        if (pid in before) cpu[name] += used - before[pid]
        memory[name] += f[22] * page
      }
      END {
        printf "{\"cpu\":["
        for (k = 0; k < 6; k++) {
          best = ""; top = 0
          for (name in cpu) if (cpu[name] > top) { top = cpu[name]; best = name }
          if (best == "") break
          printf "%s[\"%s\",%.1f]", (k ? "," : ""), best, top / (hz * interval) * 100
          delete cpu[best]
        }
        printf "],\"memory\":["
        for (k = 0; k < 6; k++) {
          best = ""; top = 0
          for (name in memory) if (memory[name] > top) { top = memory[name]; best = name }
          if (best == "") break
          printf "%s[\"%s\",%d]", (k ? "," : ""), best, top
          delete memory[best]
        }
        print "]}"
      }
    ' /proc/[0-9]*/stat 2>/dev/null
    sleep 2
  done
}

if [ "${1:-}" = processes ]; then
  processes
  exit
fi

cpu_sensor=$(hwmon k10temp)
[ -n "$cpu_sensor" ] || cpu_sensor=$(hwmon zenpower)
[ -n "$cpu_sensor" ] || cpu_sensor=$(hwmon coretemp)
gpu_sensor=$(hwmon amdgpu)
fan_sensor=$(hwmon asus)

gpu_busy=""
for busy in /sys/class/drm/card*/device/gpu_busy_percent; do
  [ -r "$busy" ] && gpu_busy=$busy && break
done
gpu_device=${gpu_busy%/gpu_busy_percent}

discrete=""
for card in /sys/class/drm/card[0-9]; do
  [ "$(cat "$card/device/vendor" 2>/dev/null)" = 0x10de ] && discrete=$card/device/power/runtime_status
done

disks="[]"
tick=0
while :; do
  if [ $((tick % 15)) -eq 0 ]; then
    disks=$(df -P -B1 / /persistent 2>/dev/null | awk 'NR > 1 { printf "%s[\"%s\",%s,%s]", (n++ ? "," : "["), $6, $3, $2 } END { print n ? "]" : "[]" }')
  fi
  tick=$((tick + 1))

  awk \
    -v cputemp="$(read_or "$cpu_sensor/temp1_input" -1)" \
    -v gputemp="$(read_or "$gpu_sensor/temp1_input" -1)" \
    -v gpu="$([ -n "$gpu_busy" ] && read_or "$gpu_busy" -1 || echo -1)" \
    -v vramused="$(read_or "$gpu_device/mem_info_vram_used" 0)" \
    -v vramtotal="$(read_or "$gpu_device/mem_info_vram_total" 0)" \
    -v fans="$(cat "$fan_sensor"/fan*_input 2>/dev/null | paste -sd, -)" \
    -v discrete="$([ -n "$discrete" ] && read_or "$discrete" unknown || echo none)" \
    -v disks="$disks" '
    FILENAME == "/proc/stat" && /^cpu/ {
      total = 0
      for (i = 2; i <= 9; i++) total += $i
      idle = $5 + $6
      if ($1 == "cpu") all = total "," idle
      else cores = cores (cores ? "," : "") "[" total "," idle "]"
    }
    FILENAME == "/proc/meminfo" { memory[substr($1, 1, length($1) - 1)] = $2 }
    FILENAME == "/proc/net/dev" && FNR > 2 {
      sub(/:/, " ")
      if ($1 !~ /^(lo|veth|docker|br-|virbr|cni|flannel)/) { rx += $2; tx += $10 }
    }
    FILENAME == "/proc/loadavg" { load = $1 "," $2 "," $3 }
    END {
      printf "{\"cpu\":[%s],\"cores\":[%s],", all, cores
      printf "\"memory\":[%d,%d,%d,%d],", memory["MemTotal"], memory["MemAvailable"], memory["SwapTotal"], memory["SwapFree"]
      printf "\"cpuTemp\":%d,\"gpuTemp\":%d,\"gpu\":%d,\"vram\":[%s,%s],", cputemp, gputemp, gpu, vramused, vramtotal
      printf "\"fans\":[%s],\"discrete\":\"%s\",\"net\":[%d,%d],\"load\":[%s],\"disks\":%s}\n", fans, discrete, rx, tx, load, disks
    }
  ' /proc/stat /proc/meminfo /proc/net/dev /proc/loadavg
  sleep 2
done
