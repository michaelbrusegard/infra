# shellcheck shell=bash
# Prints the current weather as one JSON line. The location comes from
# geoclue and is rounded to about ten kilometres before it leaves the machine.

location=$(where-am-i -t 20 -a 4 2>/dev/null | awk -F': *' '/^(Latitude|Longitude):/ { gsub(/[^0-9,.-]/, "", $2); gsub(",", ".", $2); printf "%.1f ", $2 }')
read -r latitude longitude <<<"$location"
[ -n "$latitude" ] && [ -n "$longitude" ] || exit 1

curl -fsS --max-time 15 "https://api.open-meteo.com/v1/forecast?latitude=$latitude&longitude=$longitude&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min&forecast_days=1&timezone=auto" |
  jq -c '{temperature: .current.temperature_2m, code: .current.weather_code, day: .current.is_day, high: .daily.temperature_2m_max[0], low: .daily.temperature_2m_min[0]}'
