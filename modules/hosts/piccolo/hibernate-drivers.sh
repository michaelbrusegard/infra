# shellcheck shell=bash
# Hibernating cuts the power to the DSPs and the Wi-Fi chip, but a resumed
# kernel believes they still run. "pre" unloads their drivers and "post" loads
# them again, after the resume or after a hibernation that failed. Follows
# Omarchy's hibernation-drivers.sh for these laptops.
# HIBERNATE_ROOT points every path at a fake tree for testing.
root=${HIBERNATE_ROOT:-}
state=$root/run/piccolo-hibernate
pm_async=$root/sys/power/pm_async
modules=$root/sys/module
platform=$root/sys/bus/platform
card=X1E80100LENOVOY
macros=(6aa0000.codec 6ac0000.codec 6ae0000.codec 6b00000.codec 6d44000.codec)
manager=(org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager)

bound_macros() {
  local device count=0
  for device in "${macros[@]}"; do
    [[ -e $platform/devices/$device/driver ]] && count=$((count + 1))
  done
  echo "$count"
}

speakers() {
  local device count=0
  for device in "$root"/sys/bus/soundwire/devices/sdw:*; do
    [[ -e $device/driver ]] && count=$((count + 1))
  done
  echo "$count"
}

cards() {
  cat "$root"/proc/asound/card*/id 2>/dev/null | grep -cx "$card" || :
}

# wait_for <seconds> <count> <command>
wait_for() {
  local i
  for ((i = 0; i < $1; i++)); do
    (($("$3") >= $2)) && return 0
    sleep 1
  done
  echo "$3: $("$3") of $2 after $1 s" >&2
  return 1
}

restore_dsps() {
  local device
  timeout 60 modprobe qcom_q6v5_pas || echo "loading qcom_q6v5_pas failed" >&2
  # Starts a DSP that did not come up with its driver.
  systemctl --no-block start piccolo-dsps.service || :

  # The codec macros need the audio DSP's clocks.
  wait_for 60 "${#macros[@]}" bound_macros || :

  # The SoundWire controllers are not always probed again by themselves.
  sleep 2
  for device in 6ab0000.soundwire 6b10000.soundwire; do
    [[ -e $platform/devices/$device/driver ]] ||
      echo "$device" >"$platform/drivers/qcom-soundwire/bind" || :
  done
  wait_for 30 4 speakers || :

  # The card's own rebind can use stale names, so it is bound afresh.
  sleep 2
  if (($(cards) == 0)); then
    echo sound >"$platform/drivers/snd-x1e80100/unbind" || :
    sleep 1
    echo sound >"$platform/drivers/snd-x1e80100/bind" || :
    wait_for 10 1 cards || :
  fi
}

restore() {
  [[ -d $state ]] || return 0
  [[ -s $state/pm_async ]] && cat "$state/pm_async" >"$pm_async"
  if [[ ! -d $modules/qcom_q6v5_pas ]]; then
    restore_dsps
  fi
  if [[ ! -d $modules/ath12k_wifi7 ]]; then
    timeout 30 modprobe ath12k_wifi7 || echo "loading ath12k_wifi7 failed" >&2
  fi
  if [[ -s $state/watchdog ]]; then
    busctl set-property "${manager[@]}" RuntimeWatchdogUSec t "$(<"$state/watchdog")" || :
  fi
  rm -r "$state"
  echo "drivers restored"
}

# The failed unit takes the hibernation down with it: resuming with one of
# these drivers loaded would lose the session.
refuse() {
  echo "$1, not hibernating" >&2
  restore
  exit 1
}

case "${1:-}" in
pre)
  mkdir -p "$state"
  # The driver arms the watchdog again while the image is written, when
  # everything that feeds it is frozen. A minute is too short for that.
  busctl get-property "${manager[@]}" RuntimeWatchdogUSec | cut -d' ' -f2 >"$state/watchdog"
  busctl set-property "${manager[@]}" RuntimeWatchdogUSec t 600000000 || refuse "the watchdog kept its timeout"
  # Resuming the devices in parallel stalls the restore.
  cat "$pm_async" >"$state/pm_async"
  echo 0 >"$pm_async"
  if [[ -d $modules/ath12k_wifi7 ]]; then
    timeout 30 modprobe -r ath12k_wifi7 || refuse "ath12k_wifi7 did not unload"
  fi
  if [[ -d $modules/qcom_q6v5_pas ]]; then
    timeout 60 modprobe -r qcom_q6v5_pas || refuse "qcom_q6v5_pas did not unload"
  fi
  echo "ready to hibernate"
  ;;
post)
  restore
  ;;
*)
  echo "usage: $0 pre|post" >&2
  exit 2
  ;;
esac
