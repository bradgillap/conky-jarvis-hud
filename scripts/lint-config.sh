#!/bin/sh
# Static checks — no display, no conky run. Structure of the panel files, the
# constructors they build on, the fonts, and every machine fact named in
# config.lua: drive paths, sensors, the network port, the monitor heads.
set -eu

THEME=theme.lua
LAYOUT=layout.lua
CONFIG=config.lua
HUD=scripts/hud.lua
FAIL=0

pass() { printf '[PASS] %s\n' "$1"; }
warn() { printf '[WARN] %s — %s\n' "$1" "$2"; }
fail() { printf '[FAIL] %s — %s\n' "$1" "$2"; FAIL=1; }

# 1. conky present and modern enough
if command -v conky >/dev/null 2>&1; then
    VER=$(conky -v 2>/dev/null | head -n 1 | sed 's/^conky \([0-9.]*\).*/\1/')
    MAJ=$(printf '%s\n' "$VER" | cut -d. -f1)
    if [ "$MAJ" -ge 1 ]; then
        pass "conky version $VER"
    else
        fail "conky version" "expected >= 1.22, got $VER"
    fi
else
    fail "conky version" "conky not found on PATH"
fi

# 2. config.lua is readable Lua: load it through conky's own Lua (no lua CLI is
#    needed) and fail on any error line. A broken file would otherwise leave
#    theme.lua's defaults silently in charge.
LUA_CHECK=$(mktemp /tmp/conky-lint-config.XXXXXX)
cat >"$LUA_CHECK" <<EOF
conky.config = { out_to_console = true, out_to_x = false, own_window = false, total_run_times = 1, update_interval = 1.0, lua_load = '$PWD/$CONFIG' }
conky.text = 'lint'
EOF
LUA_ERR=$(timeout 30 conky -c "$LUA_CHECK" 2>&1 >/dev/null | grep -i 'lua' | grep -v 'FOUND:' | head -n 2 | tr '\n' ' ')
rm -f "$LUA_CHECK"
if [ -n "$LUA_ERR" ]; then
    fail "$CONFIG: loads as Lua" "$LUA_ERR"
else
    pass "$CONFIG: loads as Lua"
fi
# 3. Structure: the enabled panels (config.lua's panels table) each assign
#    conky.config from layout.panel('<their own name>') and conky.text exactly
#    once, and name a draw hook that scripts/hud.lua defines; theme.lua and
#    layout.lua expose the constructors the panels build on.
PANELS=$(scripts/panel-list.sh)
[ -n "$PANELS" ] || { fail "panels" "config.lua enables no panel that has a conky-<name>.conf"; }
for CONF in $PANELS; do
    NAME=${CONF#conky-}; NAME=${NAME%.conf}
    COUNT_CONFIG=$(grep -c "^conky.config = layout.panel('$NAME')\$" "$CONF" || true)
    COUNT_TEXT=$(grep -c '^conky.text = ' "$CONF" || true)
    [ "$COUNT_CONFIG" -eq 1 ] && pass "$CONF: conky.config = layout.panel('$NAME')" || fail "$CONF: one conky.config assignment" "found $COUNT_CONFIG lines of exactly 'conky.config = layout.panel('$NAME')'"
    [ "$COUNT_TEXT" -eq 1 ] && pass "$CONF: one conky.text assignment" || fail "$CONF: one conky.text assignment" "found $COUNT_TEXT (the console test appends overrides after it)"
    if grep -q "^function conky_$NAME()" "$HUD"; then
        pass "$CONF: draw hook conky_$NAME defined in $HUD"
    else
        fail "$CONF: draw hook" "scripts/hud.lua must define conky_$NAME()"
    fi
done
for SYMBOL in 'function theme.panel(' 'function theme.load(' 'function theme.enabled(' 'return theme'; do
    grep -q "^$SYMBOL" "$THEME" && pass "$THEME: $SYMBOL" || fail "$THEME: $SYMBOL" "panels build conky.config from theme.lua"
done
for SYMBOL in 'function M.panel(' 'function M.placement(' 'function M.resolve(' 'function M.new_text(' 'function M.configure(' 'return M'; do
    grep -q "^$SYMBOL" "$LAYOUT" && pass "$LAYOUT: $SYMBOL" || fail "$LAYOUT: $SYMBOL" "panels and $HUD both build on layout.lua"
done
grep -q "^[[:space:]]*lua_load = .*scripts/hud.lua" "$THEME" && pass "$THEME: loads $HUD" || fail "$THEME: loads $HUD" "theme.panel() must set lua_load to $HUD"
for SCRIPT in scripts/tasks.sh scripts/weather.sh scripts/panel-list.sh; do
    [ -x "$SCRIPT" ] && pass "$SCRIPT: present and executable" || fail "$SCRIPT" "missing or not executable (chmod +x)"
done

# 4. Every font family named in theme.fonts is installed (body and display).
#    A file can carry several family names, so split them before matching.
INSTALLED_FAMILIES=$(fc-list : family | tr ',' '\n')
FONT_BAD=$(sed -n "/^theme.fonts = {/,/^}/s/^ *[a-z]* = '\([^']*\)'.*/\1/p" "$THEME" | while IFS= read -r FAMILY; do
    echo "$INSTALLED_FAMILIES" | grep -qxF "$FAMILY" || echo "$FAMILY"
done)
if [ -n "$FONT_BAD" ]; then
    printf '[FAIL] fonts installed — not found by fc-list: %s\n' "$(echo "$FONT_BAD" | tr '\n' ' ')"
    FAIL=1
else
    pass "fonts installed"
fi

# 5. Drives (config.drives): every path exists; a missing optional mount (a
#    network drive that is offline) is only a warning — its row reads OFFLINE.
DRIVE_OK=1
sed -n "/^ *drives = {/,/^ *},/p" "$CONFIG" | grep "^ *{ *label = " | while IFS= read -r LINE; do
    PATH_=$(printf '%s\n' "$LINE" | sed -n "s/.*path *= *'\([^']*\)'.*/\1/p")
    LABEL=$(printf '%s\n' "$LINE" | sed -n "s/.*label *= *'\([^']*\)'.*/\1/p")
    [ -n "$PATH_" ] || { printf '[FAIL] drive %s — no path\n' "$LABEL"; exit 1; }
    if [ -d "$PATH_" ]; then
        printf '[PASS] drive %s — %s exists\n' "$LABEL" "$PATH_"
    elif printf '%s\n' "$LINE" | grep -q 'optional *= *true'; then
        printf '[WARN] drive %s — %s is offline (optional)\n' "$LABEL" "$PATH_"
    else
        printf '[FAIL] drive %s — %s does not exist (mark it optional = true if it may be offline)\n' "$LABEL" "$PATH_"
        exit 1
    fi
done || DRIVE_OK=0
[ "$DRIVE_OK" -eq 1 ] && pass "drives" || fail "drives" "see above"

# 6. Sensors (config.sensors): each spec names a hwmon chip that exists and,
#    with '@device', a chip whose sysfs device has that name; 'gpu' needs
#    nvidia-smi. conky 1.22 cannot tell identical chips apart, so scripts/hud.lua
#    reads the files itself — this check mirrors its resolver.
hwmon_name() { cat "/sys/class/hwmon/hwmon$1/name" 2>/dev/null; }
hwmon_device() { basename "$(readlink -f "/sys/class/hwmon/hwmon$1/device" 2>/dev/null)" 2>/dev/null; }
SENSOR_OK=1
SENSORS=$(sed -n "/^ *sensors = {/,/^ *},/p" "$CONFIG" \
    | sed -n "s/^ *cpu *= *'\([^' ]*\)'.*/\1/p; s/.*[^a-z]sensor *= *'\([^' ]*\)'.*/\1/p")
for SPEC in $SENSORS; do
    case "$SPEC" in
        gpu)
            if command -v nvidia-smi >/dev/null 2>&1; then pass "sensor gpu — nvidia-smi present"
            else fail "sensor gpu" "nvidia-smi not found"; SENSOR_OK=0; fi
            continue ;;
    esac
    CHIP=${SPEC%%@*}; CHIP=${CHIP%%/*}
    DEV=${SPEC#*@}; case "$DEV" in "$SPEC") DEV="" ;; *) DEV=${DEV%%/*} ;; esac
    FOUND=""
    for d in /sys/class/hwmon/hwmon*; do
        n=${d##*/hwmon}
        if [ "$(hwmon_name "$n")" = "$CHIP" ]; then
            if [ -z "$DEV" ] || [ "$(hwmon_device "$n")" = "$DEV" ]; then FOUND=$n; break; fi
        fi
    done
    if [ -n "$FOUND" ]; then
        pass "sensor $SPEC — /sys/class/hwmon/hwmon$FOUND ($(hwmon_name "$FOUND"), device $(hwmon_device "$FOUND"))"
    else
        fail "sensor $SPEC" "no hwmon chip named '$CHIP'${DEV:+ with device $DEV}; list yours with: for d in /sys/class/hwmon/hwmon*; do echo \"\$d \$(cat \$d/name) \$(basename \$(readlink -f \$d/device))\"; done"
        SENSOR_OK=0
    fi
done
[ "$SENSOR_OK" -eq 1 ] && pass "sensors" || fail "sensors" "see above"

# 7. Network (config.network.interface): a named interface must exist; nil
#    means the default route's port, so a default route must exist.
INTERFACE=$(sed -n "s/^ *interface *= *'\([^']*\)'.*/\1/p" "$CONFIG" | head -n 1)
if [ -n "$INTERFACE" ]; then
    if [ -d "/sys/class/net/$INTERFACE" ]; then
        pass "network interface $INTERFACE (config.network.interface)"
    else
        fail "network interface $INTERFACE" "not present in /sys/class/net (set interface = nil to follow the default route)"
    fi
else
    ROUTE_IFACE=$(awk '$2 == "00000000" { print $1 }' /proc/net/route | head -n 1)
    if [ -n "$ROUTE_IFACE" ]; then
        pass "network interface auto-detected: $ROUTE_IFACE (default route)"
    else
        fail "network interface" "interface = nil but /proc/net/route lists no default route"
    fi
fi

# 8. Satellite dial sizes (config.placement.satellites.<name>.size): integers >= 1.
SIZE_OK=1
for SIZE in $(sed -n "/^ *satellites = {/,/^ *},/p" "$CONFIG" | sed -n "s/.*size *= *\([0-9]*\).*/\1/p"); do
    if [ -z "$SIZE" ] || [ "$SIZE" -lt 1 ] 2>/dev/null; then
        fail "satellite size $SIZE" "must be an integer >= 1 (1 = default, 2 = double, 3 = triple)"
        SIZE_OK=0
    fi
done
[ "$SIZE_OK" -eq 1 ] && pass "satellite sizes"

# 9. Monitors (config.placement.monitors): every named Xinerama head exists.
HEADS=$(xrandr --listmonitors 2>/dev/null | awk '/^Monitors:/{print $2}')
MONITORS=$(sed -n "s/^ *monitors *= *{\([^}]*\)}.*/\1/p" "$CONFIG" | tr -d ' ' | tr ',' ' ')
if [ -z "$MONITORS" ]; then
    pass "monitors: every head (xrandr reports ${HEADS:-?})"
elif [ -z "$HEADS" ]; then
    warn "monitors: $MONITORS" "xrandr is unavailable here; heads cannot be checked"
else
    MONITOR_OK=1
    for HEAD in $MONITORS; do
        if [ "$HEAD" -ge "$HEADS" ] 2>/dev/null; then
            fail "monitor head $HEAD" "only $HEADS monitor(s) reported by xrandr"
            MONITOR_OK=0
        fi
    done
    [ "$MONITOR_OK" -eq 1 ] && pass "monitor heads $MONITORS of $HEADS"
fi

if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"
    exit 1
fi
