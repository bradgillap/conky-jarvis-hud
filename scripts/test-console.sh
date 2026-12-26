#!/bin/sh
# Headless runtime test: render each panel's text buffer to stdout for 2 updates.
# Overrides are appended after the panel's own statements: conky.config is an
# ordinary table by then, so assigning its fields changes the live settings.
set -eu

PANELS="conky-left.conf conky-right.conf conky-clock.conf conky-calendar.conf"
WARNLIST=tests/known-warnings.txt
CLEAN=$(mktemp /tmp/conky-console-warnings.XXXXXX)
trap 'rm -f "$CLEAN"' EXIT
# strip comments and blank lines: an empty pattern would match every line
grep -vE '^(#|$)' "$WARNLIST" > "$CLEAN" || true

FAIL=0

filter_err() {
    # drop allowlisted lines; what remains must have no 'conky:' lines
    if [ -s "$CLEAN" ]; then
        grep -v -f "$CLEAN" "$1" 2>/dev/null | grep '^conky:' || true
    else
        grep '^conky:' "$1" || true
    fi
}

test_panel() {
    CONF=$1
    TMP=$(mktemp /tmp/conky-console.XXXXXX)
    cp "$CONF" "$TMP"
    cat >> "$TMP" <<'OVERRIDES'
conky.config.out_to_console = true
conky.config.out_to_x = false
conky.config.own_window = false
conky.config.update_interval = 1.0
conky.config.total_run_times = 2
OVERRIDES

    set +e
    timeout 30 conky -c "$TMP" > "$TMP.out" 2> "$TMP.err"
    RC=$?
    set -e

    if [ "$RC" -ne 0 ]; then
        printf '[FAIL] %s console exit code — got %s (timeout 124 means total_run_times did not end the run)\n' "$CONF" "$RC"
        head -n 20 "$TMP.err"
        FAIL=1
    else
        printf '[PASS] %s console exit code 0\n' "$CONF"
    fi

    BADERR=$(filter_err "$TMP.err")
    if [ -n "$BADERR" ]; then
        printf '[FAIL] %s console stderr — unexpected conky: lines:\n%s\n' "$CONF" "$BADERR"
        FAIL=1
    else
        printf '[PASS] %s console stderr clean\n' "$CONF"
    fi

    if grep -q 'N/A' "$TMP.out"; then
        printf '[FAIL] %s console output — N/A values found:\n' "$CONF"
        grep 'N/A' "$TMP.out" | head -n 20
        FAIL=1
    else
        printf '[PASS] %s console output has no N/A values\n' "$CONF"
    fi
    rm -f "$TMP" "$TMP.out" "$TMP.err"
}

for CONF in $PANELS; do
    test_panel "$CONF"
done

if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"
    exit 1
fi
