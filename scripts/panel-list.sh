#!/bin/sh
# Prints the panel files that config.lua keeps switched on, one per line, in the
# order of its panels table. Every harness (make run / test / preview, lint)
# asks this script instead of globbing conky-*.conf, so a panel set to false in
# config.lua is left out everywhere at once.
set -eu
cd "$(dirname "$0")/.."

sed -n "/^ *panels = {/,/^ *}/p" config.lua \
    | sed -n "s/^ *\([a-z]*\) *= *\([^,]*\),.*/\1 \2/p" \
    | while read -r NAME VALUE; do
        [ "$VALUE" = "false" ] && continue
        [ -f "conky-$NAME.conf" ] && echo "conky-$NAME.conf"
    done
