#!/bin/sh
# Start every panel config (conky-*.conf) on every monitor as daemons. Used by
# `make run` and by the GNOME autostart entry; safe to call from any directory.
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

HEADS=$(xrandr --listmonitors 2>/dev/null | awk '/^Monitors:/{print $2}')
if [ -z "$HEADS" ] || [ "$HEADS" -lt 1 ]; then
    HEADS=1
fi

# Daemons must not inherit this script's stdio: a caller piping `make run`
# would wait forever for the pipes to close. Configs are validated by make test.
head=0
while [ "$head" -lt "$HEADS" ]; do
    for panel in conky-*.conf; do
        CONKY_HEAD=$head conky -d -c "$panel" >/dev/null 2>&1
    done
    head=$((head + 1))
done
echo "started $(ls conky-*.conf | wc -l) panels on each of $HEADS monitor(s)"
