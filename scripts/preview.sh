#!/bin/sh
# Offline visual check: render every panel over the wallpaper inside Xvfb and
# write preview.png (full screen) plus one preview-<panel>.png crop per panel.
#
# Xvfb is pinned to 96 dpi: at its default 100 dpi conky scales the font by 4%
# and the rows no longer match the pitches measured in theme.row_metrics.
#
# Xvfb has no compositor, so ARGB translucency cannot be captured directly.
# Conky draws on black; each panel region is then darkened by the panel's own
# argb tint and conky's drawing is lightened onto the wallpaper. Needs the
# same packages as test-gui.sh plus ImageMagick (import, convert) and
# x11-utils (xwininfo).
set -eu

# Backdrop: "The Iron Man Chronicles" (personal-use fan artwork, rights with their
# respective owners) — https://hdqwalls.com/the-iron-man-chronicles-wallpaper
# Any 2560x1440 image works; swap in your own if you fork this setup.
WALLPAPER=the-iron-man-chronicles-71-2560x1440.jpg
SCREEN=2560x1440
SETTLE_SECONDS=8
WARNLIST=tests/known-warnings.txt

for tool in xvfb-run import convert xwininfo; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf '[FAIL] preview — %s not found on PATH\n' "$tool"
        exit 1
    fi
done

TINT=$(sed -n "s/^[[:space:]]*own_window_argb_value[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p" theme.lua)
if [ -z "$TINT" ]; then
    echo '[FAIL] preview — own_window_argb_value not found in theme.lua'
    exit 1
fi
PANELS=$(scripts/panel-list.sh)   # the windows config.lua enables
WARNCLEAN=$(mktemp /tmp/conky-preview-warnings.XXXXXX)
WORK=$(mktemp -d /tmp/conky-preview.XXXXXX)
trap 'rm -rf "$WORK" "$WARNCLEAN"' EXIT
# strip comments and blank lines: an empty pattern would match every line
grep -vE '^(#|$)' "$WARNLIST" > "$WARNCLEAN" || true
export WORK PANELS SETTLE_SECONDS

# 1. Draw the panels on a black Xvfb root and record their window geometry.
xvfb-run -a -s "-screen 0 ${SCREEN}x24 -dpi 96" sh -c '
    set -u
    pids=""
    for panel in $PANELS; do
        conky -c "$panel" 2>>"$WORK/stderr-$panel.log" &
        pids="$pids $!"
    done
    sleep "$SETTLE_SECONDS"
    import -window root "$WORK/shot.png"
    xwininfo -root -tree > "$WORK/tree.txt"
    kill $pids 2>/dev/null
    wait 2>/dev/null
    exit 0
'

# 2. Window lines look like
#      0x200002 "conky-clock": ("Conky" "Conky")  270x252+2110+50  +2110+50
#    theme.panel() titles every window "conky-<hook>", which is also the panel
#    file's name; the last pair is the absolute position. Sorted by x.
GEOMETRIES=$(grep -i '"conky' "$WORK/tree.txt" | awk '
    { name = $2; gsub(/"conky-|":/, "", name); split($(NF - 1), size, /[x+]/); split($NF, pos, "+");
      print name, size[1], size[2], pos[2], pos[3] }' | sort -n -k4)
FOUND=$(printf '%s\n' "$GEOMETRIES" | grep -c . || true)
EXPECTED=$(printf '%s\n' $PANELS | grep -c .)
if [ "$FOUND" -ne "$EXPECTED" ]; then
    printf '[FAIL] preview — expected %s conky windows, found %s:\n%s\n' "$EXPECTED" "$FOUND" "$GEOMETRIES"
    exit 1
fi

if [ -s "$WARNCLEAN" ]; then
    UNEXPECTED=$(cat "$WORK"/stderr-*.log 2>/dev/null | grep '^conky:' | grep -v -f "$WARNCLEAN" || true)
else
    UNEXPECTED=$(cat "$WORK"/stderr-*.log 2>/dev/null | grep '^conky:' || true)
fi
if [ -n "$UNEXPECTED" ]; then
    printf '[WARN] conky printed unexpected lines during the preview:\n%s\n' "$UNEXPECTED"
fi

# 3. Composite: wallpaper, then the translucent panel tint, then conky's
#    drawing (lighten keeps bright text and lets dark pixels fall through).
ALPHA=$(awk -v tint="$TINT" 'BEGIN { printf "%.3f", tint / 255 }')
DRAW=$(printf '%s\n' "$GEOMETRIES" | awk '{ printf "rectangle %d,%d %d,%d ", $3, $4, $3 + $1 - 1, $4 + $2 - 1 }')
convert -size "$SCREEN" xc:none -fill "rgba(0,0,0,$ALPHA)" -draw "$DRAW" "$WORK/tint.png"
convert "$WALLPAPER" "$WORK/tint.png" -compose over -composite "$WORK/base.png"
convert "$WORK/base.png" "$WORK/shot.png" -compose lighten -composite preview.png

printf '%s\n' "$GEOMETRIES" | while read -r NAME WIDTH HEIGHT X Y; do
    convert preview.png -crop "$((WIDTH + 60))x$((HEIGHT + 60))+$((X - 30))+$((Y - 30))" +repage "preview-$NAME.png"
    printf '[PASS] preview-%s.png — panel %sx%s at %s,%s\n' "$NAME" "$WIDTH" "$HEIGHT" "$X" "$Y"
done
printf 'preview.png written (%s over %s, tint alpha %s)\n' "$SCREEN" "$WALLPAPER" "$ALPHA"
