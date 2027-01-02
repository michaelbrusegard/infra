# shellcheck shell=bash
# One hidden screen, until nobody has used it for 30 minutes.
dir=$RUNTIME_DIRECTORY
export XDG_RUNTIME_DIR=$dir SWAYSOCK=$dir/sway
export WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1
export DBUS_SESSION_BUS_ADDRESS=unix:path=$dir/bus

touch "$dir/used"
dbus-daemon --config-file="$DBUS_CONFIG" --address="$DBUS_SESSION_BUS_ADDRESS" --nofork &
bus=$!
sway --unsupported-gpu --config "$SWAY_CONFIG" &
sway=$!

until [ -S "$dir/vnc" ] && [ -S "$dir/bus" ] && [ -s "$dir/x11" ]; do
  kill -0 "$bus"
  kill -0 "$sway"
  sleep 0.05
done
touch "$dir/ready"

while kill -0 "$sway" 2>/dev/null && [ -n "$(find "$dir/used" -mmin -30)" ]; do
  sleep 10
done
