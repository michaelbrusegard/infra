# shellcheck shell=bash
set -eu

# The first argument is a JSON file of app shortcuts:
# { "<id>": { "name": ..., "class": <regex>, "keys": { "<keys>": "<action>" } } }
apps=$1

class=$(hyprctl -j activewindow | jq -r '.class // ""')

desktop=$(hyprctl -j binds | jq -r '
  def mods($m):
    [ (if ($m / 4 | floor) % 2 == 1 then "Cmd" else empty end),
      (if ($m / 64 | floor) % 2 == 1 then "Ctrl" else empty end),
      (if ($m / 8 | floor) % 2 == 1 then "Option" else empty end),
      (if $m % 2 == 1 then "Shift" else empty end) ];
  def key($k):
    { "slash": "/", "grave": "`", "minus": "−", "equal": "=", "RETURN": "Return",
      "Return": "Return", "SPACE": "Space", "space": "Space", "ESCAPE": "Esc",
      "Escape": "Esc", "Tab": "Tab", "mouse:272": "Left drag", "mouse:273": "Right drag" }[$k]
    // (if ($k | startswith("XF86")) then "Media key"
        elif ($k | startswith("switch:")) then "Lid"
        else $k end);
  .[] | select((.description // "") != "")
  | "\(.description)  ·  \((mods(.modmask) + [key(.key)]) | join("+"))  ·  Desktop"')

focused=$(jq -r --arg class "$class" '
  to_entries[] | select(.value.class as $c | $class | test($c))
  | .value as $app | $app.keys | to_entries[] | "\(.value)  ·  \(.key)  ·  \($app.name)"' "$apps")

others=$(jq -r --arg class "$class" '
  to_entries[] | select(.value.class as $c | ($class | test($c)) | not)
  | .value as $app | $app.keys | to_entries[] | "\(.value)  ·  \(.key)  ·  \($app.name)"' "$apps")

printf '%s\n' "$focused" "$desktop" "$others" | sed '/^$/d' |
  vicinae dmenu --navigation-title "Keyboard shortcuts" --placeholder "Search shortcuts" \
    --section-title "{count} shortcuts" --no-quick-look >/dev/null || true
