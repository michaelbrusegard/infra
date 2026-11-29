# shellcheck shell=bash
set -eu

notify() {
  notify-send -a "$1" "${@:2}"
}

freeze_and_select() {
  local region
  wayfreeze --hide-cursor &
  local freezer=$!
  sleep 0.15
  if ! region=$(slurp -d); then
    kill "$freezer" 2>/dev/null || true
    return 1
  fi
  local status=0
  grim -g "$region" "$1" || status=$?
  kill "$freezer" 2>/dev/null || true
  return "$status"
}

case "${1:-}" in
screen | area)
  file="$HOME/Pictures/Screenshot $(date '+%Y-%m-%d at %H.%M.%S').png"
  if [ "$1" = area ]; then
    freeze_and_select "$file" || exit 0
  else
    grim -o "$(hyprctl -j activeworkspace | jq -r .monitor)" "$file"
  fi
  wl-copy --type image/png <"$file"
  notify Screenshot -i "$file" "Screenshot saved" "$(basename "$file")"
  ;;

text)
  image=$(mktemp --suffix .png)
  trap 'rm -f "$image"' EXIT
  freeze_and_select "$image" || exit 0
  if code=$(zbarimg --quiet --raw "$image" 2>/dev/null) && [ -n "$code" ]; then
    printf '%s' "$code" | wl-copy
    notify "Copy text" "QR code copied" "$code"
    exit 0
  fi
  text=$(tesseract "$image" - -l eng+nor 2>/dev/null | sed -e 's/[[:space:]]*$//' -e '/./,$!d')
  if [ -z "$text" ]; then
    notify "Copy text" "No text found"
    exit 0
  fi
  printf '%s' "$text" | wl-copy
  notify "Copy text" "Text copied" "$text"
  ;;

record)
  if [ "${2:-}" = audio ]; then
    audio=(--audio=@DEFAULT_MONITOR@)
  else
    audio=()
  fi
  region=$(slurp -d -o) || exit 1
  mkdir -p "$HOME/Videos"
  file="$HOME/Videos/Recording $(date '+%Y-%m-%d at %H.%M.%S').mp4"
  echo "$file"
  exec wf-recorder --no-damage --framerate 30 --geometry "$region" "${audio[@]}" -f "$file"
  ;;

*)
  echo "usage: capture screen|area|text|record [audio]" >&2
  exit 2
  ;;
esac
