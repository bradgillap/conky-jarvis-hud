#!/bin/sh
# Prints the MISSIONS card data, tab-separated, for layout.lua (row count at
# load) and scripts/hud.lua (text and Cairo bullets):
#   open  due_today  late  due_total  done_today
#   index  title  priority  due_epoch  state     (state: late | today | soon | none)
#
# Reads the Vikunja instance from keys.lua (vikunja_url, vikunja_token). Two
# API calls: the open tasks — soonest due first, overdue before that, then by
# priority, tasks without a due date last — and the tasks completed today.
# layout.lua keeps the first config.services.missions.max_rows of them.
#
# The result is cached for a minute so every conky process shares one request;
# a failed fetch keeps the previous cache, and a setup without Vikunja prints
# nothing (the card hides itself).
set -u
cd "$(dirname "$0")/.."

CACHE="${XDG_RUNTIME_DIR:-/tmp}/conky-hud-tasks.tsv"
TTL=60
TAB=$(printf '\t')

setting() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" keys.lua
}

URL=$(setting vikunja_url)
TOKEN=$(setting vikunja_token)
if [ -z "$URL" ] || [ -z "$TOKEN" ]; then
    exit 0
fi

fresh() {
    [ -f "$CACHE" ] && [ "$(($(date +%s) - $(stat -c %Y "$CACHE")))" -lt "$TTL" ]
}

if fresh; then
    cat "$CACHE"
    exit 0
fi

WORK=$(mktemp -d "${CACHE%.tsv}.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# Vikunja lists tasks with no due date as 0001-01-01: those sort last, then
# by due date (ISO strings sort chronologically), then by priority.
if ! curl -sf -m 10 -H "Authorization: Bearer $TOKEN" --get "$URL/api/v1/tasks" \
    --data-urlencode 'filter=done = false' --data-urlencode 'per_page=50' >"$WORK/open.json"; then
    if [ -f "$CACHE" ]; then cat "$CACHE"; fi
    exit 0
fi
if ! curl -sf -m 10 -H "Authorization: Bearer $TOKEN" --get "$URL/api/v1/tasks" \
    --data-urlencode 'filter=done = true && done_at >= now/d' --data-urlencode 'per_page=100' >"$WORK/done.json"; then
    if [ -f "$CACHE" ]; then cat "$CACHE"; fi
    exit 0
fi
if ! jq -e 'type == "array"' "$WORK/open.json" "$WORK/done.json" >/dev/null 2>&1; then
    if [ -f "$CACHE" ]; then cat "$CACHE"; fi
    exit 0
fi

DONE_TODAY=$(jq 'length' "$WORK/done.json")
jq -r 'sort_by([.due_date == "0001-01-01T00:00:00Z" or .due_date == null, .due_date, -.priority])
        | .[] | [(.index | tostring), (.title | gsub("[\\t\\n\\r]"; " ")), (.priority | tostring), (.due_date // "0001-01-01T00:00:00Z")]
        | @tsv' "$WORK/open.json" >"$WORK/open.tsv"

NOW=$(date +%s)
TODAY=$(date -d 'today 00:00:00' +%s)
TOMORROW=$(date -d 'tomorrow 00:00:00' +%s)
OPEN=0
DUE_TODAY=0
LATE=0
: >"$WORK/body"
while IFS="$TAB" read -r INDEX TITLE PRIORITY DUE; do
    [ -n "$INDEX" ] || continue
    OPEN=$((OPEN + 1))
    STATE=none
    EPOCH=0
    case "$DUE" in
        0001-01-01*) ;;
        *)
            EPOCH=$(date -d "$DUE" +%s 2>/dev/null || echo 0)
            if [ "$EPOCH" -gt 0 ]; then
                if [ "$EPOCH" -lt "$NOW" ]; then
                    STATE=late
                    LATE=$((LATE + 1))
                elif [ "$EPOCH" -ge "$TODAY" ] && [ "$EPOCH" -lt "$TOMORROW" ]; then
                    STATE=today
                    DUE_TODAY=$((DUE_TODAY + 1))
                else
                    STATE=soon
                fi
            fi
            ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\n' "$INDEX" "$TITLE" "$PRIORITY" "$EPOCH" "$STATE" >>"$WORK/body"
done <"$WORK/open.tsv"

{
    printf '%s\t%s\t%s\t%s\t%s\n' "$OPEN" "$DUE_TODAY" "$LATE" "$((DUE_TODAY + DONE_TODAY))" "$DONE_TODAY"
    cat "$WORK/body"
} >"$WORK/result"
mv "$WORK/result" "$CACHE"
cat "$CACHE"
