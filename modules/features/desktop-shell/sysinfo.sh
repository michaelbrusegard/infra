# shellcheck shell=bash
# With no argument: one JSON object every two seconds with the raw counters
# the bar turns into rates and graphs. CPU ticks overall and per core,
# memory and swap, the CPU temperature, fans, network bytes, the load
# average, every GPU and, every thirty seconds, disk use. A GPU that is
# runtime-suspended is only asked whether it sleeps, which never wakes it.
#
# With `processes`: the busiest programs by CPU and by memory, summed over
# their processes, every two seconds. With `tree <pid>`: the CPU and memory
# of that process and everything it started. The bar runs these only while
# the view that shows them is open.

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
    if [ -z "${warm:-}" ]; then
      warm=1
      sleep 0.5
    else
      sleep 2
    fi
  done
}

tree() {
  local root=$1 snapshot
  [ "$root" -gt 1 ] 2>/dev/null || exit 1
  snapshot=$(mktemp)
  trap 'rm -f "$snapshot"' EXIT
  while :; do
    awk -v root="$root" -v hz="$(getconf CLK_TCK)" -v page="$(getconf PAGESIZE)" -v snapshot="$snapshot" -v interval="${pause:-2}" '
      BEGIN {
        while ((getline line < snapshot) > 0) {
          split(line, f, " ")
          before[f[1]] = f[2]
        }
        close(snapshot)
        printf "" > snapshot
      }
      FNR == 1 {
        shut = 0
        for (i = length($0); i > 0; i--) if (substr($0, i, 1) == ")") { shut = i; break }
        if (!shut) next
        split(substr($0, shut + 2), f, " ")
        pid = $1
        parent[pid] = f[2]
        used[pid] = f[12] + f[13]
        rss[pid] = f[22] * page
      }
      END {
        n = 0
        for (pid in parent) {
          p = pid
          while (p != "" && p != root && p > 1) p = parent[p]
          if (p != root) continue
          n++
          print pid, used[pid] >> snapshot
          if (pid in before) cpu += used[pid] - before[pid]
          memory += rss[pid]
        }
        printf "{\"cpu\":%.1f,\"memory\":%d,\"count\":%d}\n", cpu / (hz * interval) * 100, memory, n
      }
    ' /proc/[0-9]*/stat 2>/dev/null
    if [ -z "${pause:-}" ]; then
      pause=0.5
    else
      pause=2
    fi
    sleep "$pause"
  done
}

# One JSON object per GPU. A suspended GPU's other attributes are left
# unread, as reading them resumes it.
gpus() {
  local card dev vendor state hw kind name sep=""
  printf "["
  for card in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
    dev=$card/device
    [ -r "$dev/vendor" ] || continue
    vendor=$(cat "$dev/vendor")
    state=$(read_or "$dev/power/runtime_status" active)
    case $vendor in
    0x1002) name=amd ;;
    0x10de) name=nvidia ;;
    0x8086) name=intel ;;
    *) continue ;;
    esac
    printf '%s{"card":"%s","vendor":"%s","state":"%s"' "$sep" "${card##*/}" "$name" "$state"
    sep=","
    if [ "$state" = active ] && [ "$name" = amd ]; then
      for hw in "$dev"/hwmon/hwmon*; do break; done
      kind=discrete
      [ "$(read_or "$dev/mem_info_vram_total" 0)" -lt 4294967296 ] && kind=integrated
      printf ',"kind":"%s","busy":%s,"temp":%s,"power":%s,"powerLabel":"%s","clock":%s,"vram":[%s,%s],"gtt":[%s,%s]' \
        "$kind" "$(read_or "$dev/gpu_busy_percent" -1)" "$(read_or "$hw/temp1_input" -1)" \
        "$(read_or "$hw/power1_average" "$(read_or "$hw/power1_input" -1)")" "$(read_or "$hw/power1_label" "")" \
        "$(read_or "$hw/freq1_input" -1)" \
        "$(read_or "$dev/mem_info_vram_used" 0)" "$(read_or "$dev/mem_info_vram_total" 0)" \
        "$(read_or "$dev/mem_info_gtt_used" 0)" "$(read_or "$dev/mem_info_gtt_total" 0)"
    elif [ "$name" = intel ]; then
      printf ',"kind":"integrated","clock":%s' "$(($(read_or "$card/gt_cur_freq_mhz" -1) * 1000000))"
    else
      printf ',"kind":"discrete"'
    fi
    printf "}"
  done
  printf "]"
}

case "${1:-}" in
processes)
  processes
  exit
  ;;
tree)
  tree "$2"
  exit
  ;;
esac

cpu_sensor=$(hwmon k10temp)
[ -n "$cpu_sensor" ] || cpu_sensor=$(hwmon zenpower)
[ -n "$cpu_sensor" ] || cpu_sensor=$(hwmon coretemp)
fan_sensor=$(hwmon asus)

disks="[]"
tick=0
while :; do
  if [ $((tick % 15)) -eq 0 ]; then
    disks=$(df -P -B1 / /persistent 2>/dev/null | awk 'NR > 1 { printf "%s[\"%s\",%s,%s]", (n++ ? "," : "["), $6, $3, $2 } END { print n ? "]" : "[]" }')
  fi
  tick=$((tick + 1))

  awk \
    -v cputemp="$(read_or "$cpu_sensor/temp1_input" -1)" \
    -v gpus="$(gpus)" \
    -v fans="$(cat "$fan_sensor"/fan*_input 2>/dev/null | paste -sd, -)" \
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
      printf "\"cpuTemp\":%d,\"gpus\":%s,", cputemp, gpus
      printf "\"fans\":[%s],\"net\":[%d,%d],\"load\":[%s],\"disks\":%s}\n", fans, rx, tx, load, disks
    }
  ' /proc/stat /proc/meminfo /proc/net/dev /proc/loadavg
  sleep 2
done
