#!/bin/sh
# Rendering smoke test inside Xvfb: every panel must stay alive and stay quiet.
set -eu

PANELS="conky-left.conf conky-right.conf conky-clock.conf conky-calendar.conf"
WARNLIST=tests/known-warnings.txt
CLEAN=$(mktemp /tmp/conky-gui-warnings.XXXXXX)
trap 'rm -f "$CLEAN"' EXIT
# strip comments and blank lines: an empty pattern would match every line
grep -vE '^(#|$)' "$WARNLIST" > "$CLEAN" || true

if ! command -v xvfb-run >/dev/null 2>&1; then
    printf '[FAIL] xvfb-run — install the xvfb package (Debian: apt install xvfb)\n'
    echo "RESULT: FAIL"
    exit 1
fi

filter_err() {
    if [ -s "$CLEAN" ]; then
        grep -v -f "$CLEAN" "$1" 2>/dev/null | grep '^conky:' || true
    else
        grep '^conky:' "$1" || true
    fi
}

FAIL=0

for CONF in $PANELS; do
    TMP=$(mktemp /tmp/conky-gui.XXXXXX)
    set +e
    timeout 12 xvfb-run -a -s "-screen 0 1280x1024x24 -dpi 96" conky -c "$CONF" > "$TMP.out" 2> "$TMP.err"
    RC=$?
    set -e

    if [ "$RC" -eq 124 ]; then
        printf '[PASS] %s gui run alive after 12s (killed by timeout as expected)\n' "$CONF"
    elif [ "$RC" -eq 0 ]; then
        printf '[FAIL] %s gui run — conky exited on its own before the 12s window\n' "$CONF"
        head -n 20 "$TMP.err"
        FAIL=1
    else
        printf '[FAIL] %s gui run — unexpected exit code %s\n' "$CONF" "$RC"
        head -n 20 "$TMP.err"
        FAIL=1
    fi

    BADERR=$(filter_err "$TMP.err")
    if [ -n "$BADERR" ]; then
        printf '[FAIL] %s gui stderr — unexpected conky: lines:\n%s\n' "$CONF" "$BADERR"
        FAIL=1
    else
        printf '[PASS] %s gui stderr clean\n' "$CONF"
    fi
    rm -f "$TMP" "$TMP.out" "$TMP.err"
done

if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"
    exit 1
fi
