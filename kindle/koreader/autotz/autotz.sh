#!/bin/sh
# Kindle do Daniel: set the time zone from where the Wi-Fi connection is.
# Asks ipapi.co (fallback ip-api.com) for the zone name of this internet
# connection, then installs the matching file from ./zoneinfo as the
# Kindle's time zone. Run in the background by KOReader.
D=/mnt/us/koreader/autotz
SYS=/var/local/system
LOG=$D/autotz.log
LOCK=/tmp/autotz.lock
STAMP=/tmp/autotz.last

mkdir "$LOCK" 2>/dev/null || exit 0
trap 'rmdir "$LOCK"' EXIT

# Already checked in the last 30 minutes: nothing to do.
now=$(date +%s)
if [ "$1" != "force" ] && [ -f "$STAMP" ] && [ $((now - $(cat "$STAMP"))) -lt 1800 ]; then
    exit 0
fi

valid() {
    case "$1" in
        ""|*..*|/*|*[!A-Za-z0-9_/+-]*) return 1 ;;
    esac
    [ -f "$D/zoneinfo/$1" ] && [ "$(head -c4 "$D/zoneinfo/$1")" = "TZif" ]
}

# Wi-Fi may still be coming up after waking: try for about a minute.
zone=""
for i in 1 2 3 4 5 6; do
    zone=$(curl -s -m 10 https://ipapi.co/timezone 2>/dev/null)
    valid "$zone" && break
    zone=$(curl -s -m 10 "http://ip-api.com/line/?fields=timezone" 2>/dev/null)
    valid "$zone" && break
    zone=""
    sleep 10
done
[ -n "$zone" ] || exit 0
date +%s > "$STAMP"

current=$(awk -F'=' '/KINDLE_TZ/{print $2}' "$SYS/tzVar" 2>/dev/null)
if [ "$current" = "$zone" ] && cmp -s "$D/zoneinfo/$zone" "$SYS/tz"; then
    exit 0
fi
cat "$D/zoneinfo/$zone" > "$SYS/tz" && echo "KINDLE_TZ=$zone" > "$SYS/tzVar"
echo "$(date '+%Y-%m-%d %H:%M %Z') ${current:-?} -> $zone" >> "$LOG"
