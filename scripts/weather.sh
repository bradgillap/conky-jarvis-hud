#!/bin/sh
# Prints "<description> <temp>C" for the INFO card of conky-left.conf.
# OpenWeather is used when keys.lua has a key and a city id; wttr.in (no key)
# is the fallback, also whenever OpenWeather does not answer with weather data
# (a new key can take hours to activate). Called from the panel with execi, so
# it must stay quick and quiet.
set -u
cd "$(dirname "$0")/.."

setting() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" keys.lua
}

KEY=$(setting openweather_key)
CITY=$(setting openweather_city_id)

if [ -n "$KEY" ] && [ -n "$CITY" ]; then
    WEATHER=$(curl -s -m 10 "api.openweathermap.org/data/2.5/weather?id=$CITY&units=metric&appid=$KEY" \
        | jq -r 'if .weather then "\(.weather[0].description) \(.main.temp|floor)C" else empty end' 2>/dev/null)
    if [ -n "$WEATHER" ]; then
        echo "$WEATHER"
        exit 0
    fi
fi
curl -s -m 10 'wttr.in/?format=%C+%t&m'
