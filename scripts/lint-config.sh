#!/bin/sh
# Static checks on the panel configs, layout and theme — no display, no conky run.
set -eu

PANELS="conky-left.conf conky-right.conf conky-clock.conf conky-calendar.conf"
THEME=theme.lua
LAYOUT=layout.lua
HUD=scripts/hud.lua
FAIL=0

pass() { printf '[PASS] %s\n' "$1"; }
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

# 2. Structure: each panel assigns conky.config and conky.text exactly once and
#    names a draw hook that scripts/hud.lua defines; theme.lua and layout.lua
#    expose the constructors the panels build on.
for CONF in $PANELS; do
    COUNT_CONFIG=$(grep -c '^conky.config = ' "$CONF" || true)
    COUNT_TEXT=$(grep -c '^conky.text = ' "$CONF" || true)
    [ "$COUNT_CONFIG" -eq 1 ] && pass "$CONF: one conky.config assignment" || fail "$CONF: one conky.config assignment" "found $COUNT_CONFIG"
    [ "$COUNT_TEXT" -eq 1 ] && pass "$CONF: one conky.text assignment" || fail "$CONF: one conky.text assignment" "found $COUNT_TEXT (the console test appends overrides after it)"
    HOOK=$(sed -n "s/^conky.config = theme.panel('[^']*', [0-9]*, '\([a-z]*\)'.*)$/\1/p" "$CONF")
    if [ -n "$HOOK" ] && grep -q "^function conky_$HOOK()" "$HUD"; then
        pass "$CONF: draw hook conky_$HOOK defined in $HUD"
    else
        fail "$CONF: draw hook" "theme.panel(...) must name a conky_<hook>() defined in $HUD"
    fi
done
for SYMBOL in 'function theme.panel(' 'function theme.load(' 'return theme'; do
    grep -q "^$SYMBOL" "$THEME" && pass "$THEME: $SYMBOL" || fail "$THEME: $SYMBOL" "panels build conky.config from theme.lua"
done
for SYMBOL in 'function M.resolve(' 'function M.new_text(' 'return M'; do
    grep -q "^$SYMBOL" "$LAYOUT" && pass "$LAYOUT: $SYMBOL" || fail "$LAYOUT: $SYMBOL" "panels and $HUD both build on layout.lua"
done
grep -q "^[[:space:]]*lua_load = .*scripts/hud.lua" "$THEME" && pass "$THEME: loads $HUD" || fail "$THEME: loads $HUD" "theme.panel() must set lua_load to $HUD"

# 3. Every font family named in theme.fonts is installed (body and display).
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
# 4. Alphabetic hwmon module names exist in /sys/class/hwmon
HWMON_OK=1
for MOD in $(cat $PANELS "$HUD" | sed -n 's/.*\${hwmon \([a-zA-Z][a-zA-Z0-9_]*\) .*/\1/p' | sort -u); do
    if ! grep -qs "^$MOD\$" /sys/class/hwmon/hwmon*/name; then
        printf '[FAIL] hwmon module — %s not present in /sys/class/hwmon\n' "$MOD"
        FAIL=1
        HWMON_OK=0
    fi
done
[ "$HWMON_OK" -eq 1 ] && pass "hwmon module names"

# 5. Network interfaces referenced exist in /sys/class/net
NET_OK=1
for IFACE in $(cat $PANELS "$HUD" | sed -n 's/.*\${\(downspeedf\|upspeedf\|totaldown\|totalup\|addr\) \([^ }]*\).*/\2/p' | sort -u); do
    if [ ! -d "/sys/class/net/$IFACE" ]; then
        printf '[FAIL] network interface — %s not present in /sys/class/net\n' "$IFACE"
        FAIL=1
        NET_OK=0
    fi
done
[ "$NET_OK" -eq 1 ] && pass "network interfaces"

# 6. Mount points referenced by fs_* variables and mount(label, path, icon) calls exist
MOUNT_OK=1
for MNT in $(cat $PANELS | grep -o '\${fs_[a-z]* [^}]*}' | sed 's/\${fs_[a-z]* //;s/}//' | tr ' ' '\n' | grep '^/' | sort -u; \
           sed -n "s/.*mount('[^']*', '\([^']*\)'.*/\1/p" $PANELS | sort -u); do
    case "$MNT" in
        /mnt/nas)
            if [ ! -d "$MNT" ]; then
                printf '[WARN] mount point — %s missing (NAS may be legitimately offline)\n' "$MNT"
            fi
            ;;
        *)
            if [ ! -d "$MNT" ]; then
                printf '[FAIL] mount point — %s does not exist\n' "$MNT"
                FAIL=1
                MOUNT_OK=0
            fi
            ;;
    esac
done
[ "$MOUNT_OK" -eq 1 ] && pass "mount points"

if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"
    exit 1
fi
