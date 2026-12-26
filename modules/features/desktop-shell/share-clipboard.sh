# shellcheck shell=bash
# Prints what the clipboard holds as {"paths": [...]} or {"text": "..."}: files
# copied in the file manager, a picture saved to a file, or text. Fails when it
# holds none of these.
types=$(wl-paste --list-types)

if grep -qx 'text/uri-list' <<<"$types"; then
  wl-paste --no-newline --type text/uri-list |
    jq -Rnc '{paths: [inputs | rtrimstr("\r") | select(startswith("file://")) | ltrimstr("file://") | @urid]}'
elif grep -qx 'image/png' <<<"$types"; then
  dir="$XDG_RUNTIME_DIR/desktop-shell-share"
  mkdir -p "$dir"
  rm -f "$dir"/*.png
  file="$dir/Clipboard $(date '+%Y-%m-%d %H.%M.%S').png"
  wl-paste --type image/png >"$file"
  jq -nc --arg file "$file" '{paths: [$file]}'
else
  wl-paste --no-newline --type text | jq -Rsce 'select(. != "") | {text: .}'
fi
