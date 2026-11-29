# shellcheck shell=bash
# Prints the current weather as one JSON line. The location comes from
# geoclue and is rounded to about ten kilometres before it leaves the machine.

location=$(where-am-i -t 20 -a 4 2>/dev/null | awk -F': *' '/^(Latitude|Longitude):/ { gsub(/[^0-9,.-]/, "", $2); gsub(",", ".", $2); printf "%.1f ", $2 }')
read -r latitude longitude <<<"$location"
[ -n "$latitude" ] && [ -n "$longitude" ] || exit 1

curl -fsS --max-time 15 "https://api.open-meteo.com/v1/forecast?latitude=$latitude&longitude=$longitude&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,wind_direction_10m,weather_code,is_day&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset&forecast_days=7&timezone=auto" |
  jq -c '
    .current.time[0:13] as $now
    | (.hourly.time | map(. >= ($now + ":00")) | index(true) // 0) as $from
    | {
        temperature: .current.temperature_2m,
        feels: .current.apparent_temperature,
        humidity: .current.relative_humidity_2m,
        wind: .current.wind_speed_10m,
        windDirection: .current.wind_direction_10m,
        code: .current.weather_code,
        day: .current.is_day,
        high: .daily.temperature_2m_max[0],
        low: .daily.temperature_2m_min[0],
        rain: .daily.precipitation_probability_max[0],
        sunrise: .daily.sunrise[0],
        sunset: .daily.sunset[0],
        hours: [range($from; $from + 12) as $i | {time: .hourly.time[$i], temperature: .hourly.temperature_2m[$i], code: .hourly.weather_code[$i], day: .hourly.is_day[$i], rain: .hourly.precipitation_probability[$i]}],
        days: [range(0; 7) as $i | {date: .daily.time[$i], code: .daily.weather_code[$i], high: .daily.temperature_2m_max[$i], low: .daily.temperature_2m_min[$i], rain: .daily.precipitation_probability_max[$i]}]
      }'
