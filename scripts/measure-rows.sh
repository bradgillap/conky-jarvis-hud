#!/bin/sh
# Measures how conky sizes text rows for the theme's body font at 96 dpi — run
# this whenever theme.fonts.body or theme.body_font_size changes, then copy the
# printed table into layout.lua (M.stretch, M.glyph_center).
#
# usage: scripts/measure-rows.sh ['Font Family' size]
# Defaults come from theme.lua. Needs Xvfb and ImageMagick (like make preview).
#
# Two numbers matter per font size. conky's size pass credits a row that
# contains a larger font with that font's full height (window height), but its
# draw pass only moves the baseline down by the larger ascent and ends the row
# with the default font's descent (where the next row's text lands). layout.lua
# positions graphics from the drawn pitch and checks the window from the size
# pitch, so both are measured here from the same run.
set -eu

THEME=theme.lua
FAMILY=${1:-$(sed -n "/^theme.fonts = {/,/^}/s/^ *body = '\([^']*\)'.*/\1/p" "$THEME")}
SIZE=${2:-$(sed -n 's/^theme.body_font_size = \([0-9]*\).*/\1/p' "$THEME")}
STRETCH_SIZES=${STRETCH_SIZES:-"13 14 15 16 17 18 24 28 31 34 36 38 40"}
WORK=$(mktemp -d /tmp/conky-rows.XXXXXX)
echo "screenshots and configs kept in $WORK"

# Runs one config inside Xvfb and prints its window geometry.
cat >"$WORK/run.sh" <<'EOF'
conky -c "$1" >/dev/null 2>&1 &
pid=$!
sleep 3
win=$(xwininfo -root -tree | grep -i 'conky' | head -n 1 | awk '{print $1}')
[ -n "$win" ] || { echo "no window"; kill $pid; exit 1; }
xwininfo -id "$win" | awk '/Height:/{print "height " $2}'
[ -z "${3:-}" ] || import -window "$win" "$3"
kill $pid 2>/dev/null
wait $pid 2>/dev/null
true
EOF

# write_conf FILE ROWS-FILE
write_conf() {
    cat >"$1" <<EOF
conky.config = {
    out_to_x = true, own_window = true, own_window_type = 'desktop',
    own_window_transparent = true, own_window_argb_visual = true, own_window_argb_value = 100,
    own_window_hints = 'undecorated,below,skip_taskbar,skip_pager', double_buffer = true,
    alignment = 'top_left', gap_x = 10, gap_y = 10, xinerama_head = 0,
    minimum_width = 360, maximum_width = 360, minimum_height = 0, update_interval = 1.0,
    use_xft = true, font = '$FAMILY:size=$SIZE', default_color = '#ffffff',
}
conky.text = [[$(cat "$2")
]]
EOF
}

plain() { # COUNT -> COUNT rows of "H"
    i=0
    while [ "$i" -lt "$1" ]; do echo 'H'; i=$((i + 1)); done
}

# measure NAME LINES ROWS-FILE [SCREENSHOT] -> prints "height N"
measure() {
    write_conf "$WORK/$1.conf" "$3"
    xvfb-run -a -s "-screen 0 640x1600x24 -dpi 96" sh "$WORK/run.sh" "$WORK/$1.conf" "$2" "${4:-}"
}

# band_tops IMAGE -> y of each bright band's first row in the first text column
band_tops() {
    convert "$1" -colorspace Gray -depth 8 gray:- |
        od -An -v -tu1 |
        awk -v w="$(identify -format '%w' "$1")" '{
            for (i = 1; i <= NF; i++) { x = n % w; y = int(n / w); if (x < 40 && $i > max[y]) max[y] = $i; n++ }
        } END {
            inband = 0
            for (y = 0; y < 300; y++) {
                lit = (max[y] + 0 > 90)
                if (lit && !inband) { printf "%d ", y; inband = 1 }
                if (!lit && inband) { last_end = y - 1; inband = 0 }
            }
            printf "\n"
        }'
}

height_of() { sed -n 's/^height //p' "$1"; }

echo "font: $FAMILY:size=$SIZE"
plain 20 >"$WORK/A.rows"
measure A 20 "$WORK/A.rows" "$WORK/A.png" >"$WORK/A.out"
plain 21 >"$WORK/A0.rows"
measure A0 21 "$WORK/A0.rows" >"$WORK/A0.out"
HEIGHT_A=$(height_of "$WORK/A.out")
HEIGHT_A0=$(height_of "$WORK/A0.out")
ROW=$((HEIGHT_A0 - HEIGHT_A))
echo "plain row: drawn pitch $ROW px, window pitch $ROW px (window $HEIGHT_A0 px for 21 rows)"

BANDS=$(band_tops "$WORK/A.png")
FIRST=${BANDS%% *}
echo "glyph centre within a row: $((FIRST + 5))   (first glyph band starts at y=$FIRST)"

# The stretch names the body family explicitly: an empty family in ${font}
# would resolve to fontconfig's default family, not the body font.
echo "-- stretch sizes: font size -> drawn pitch (next row's glyphs) / size pitch (window)"
ZW=$(printf '\342\200\213')
for S in $STRETCH_SIZES; do
    {
        i=0
        while [ "$i" -lt 21 ]; do printf 'H${font %s:size=%s}%s${font}\n' "$FAMILY" "$S" "$ZW"; i=$((i + 1)); done
    } >"$WORK/S.rows"
    measure S 21 "$WORK/S.rows" "$WORK/S.png" >"$WORK/S.out" || { echo "    [$S] = { failed },"; continue; }
    HEIGHT=$(height_of "$WORK/S.out")
    SIZE_PITCH=$(( (HEIGHT - 10) / 21 ))
    BANDS=$(band_tops "$WORK/S.png")
    set -- $BANDS
    DRAWN=$(($2 - $1))
    echo "    [$S] = { drawn = $DRAWN, size = $SIZE_PITCH },   -- window $HEIGHT px for 21 rows"
done
