#!/bin/sh
# Start every enabled panel (scripts/panel-list.sh → config.lua panels) on every
# configured monitor (config.lua placement.monitors, or every monitor xrandr
# reports) as daemons. Used by `make run` and by the GNOME autostart entry;
# safe to call from any directory.
#
# conky draws one window per process and xinerama_head selects the monitor, so
# each panel runs once per head with CONKY_HEAD naming it (theme.panel() reads
# the variable). Head 0 is the primary monitor.
set -eu
cd "$(dirname "$0")/.."

if pgrep -x conky >/dev/null 2>&1; then
    echo "conky is already running; run 'make stop' first" >&2
    exit 1
fi

PANELS=$(scripts/panel-list.sh)
if [ -z "$PANELS" ]; then
    echo "no panel is enabled in config.lua (panels = { ... })" >&2
    exit 1
fi

# config.placement.monitors: "{ 0, 1 }" names the heads; nil or {} = every one.
MONITORS=$(sed -n "s/^ *monitors *= *{\([^}]*\)}.*/\1/p" config.lua | tr -d ' ' | tr ',' ' ')
if [ -z "$MONITORS" ]; then
    HEADS=$(xrandr --listmonitors 2>/dev/null | awk '/^Monitors:/{print $2}')
    if [ -z "$HEADS" ] || [ "$HEADS" -lt 1 ]; then
        HEADS=1
    fi
    head=0
    while [ "$head" -lt "$HEADS" ]; do
        MONITORS="$MONITORS $head"
        head=$((head + 1))
    done
fi

# Daemons must not inherit this script's stdio: a caller piping `make run`
# would wait forever for the pipes to close. Configs are validated by make test.
for head in $MONITORS; do
    for panel in $PANELS; do
        CONKY_HEAD=$head conky -d -c "$panel" >/dev/null 2>&1
    done
done
echo "started $(echo $PANELS | wc -w) panels on each of $(echo $MONITORS | wc -w) monitor(s): $(echo $PANELS | tr '\n' ' ')"
