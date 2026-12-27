#!/usr/bin/env bash
# An exploratory pass, not a test: does a Tags chip appear once the audio row is selected?
#
# The metadata job looks for a chip labelled Tags on the card and never finds one, and it never selects
# the audio row first. This does exactly that, photographs every state, and prints every label it saw.
# It asserts nothing and it exits 0 whatever it finds - the evidence is the point.
#
# Usage: scripts/tags-explore.sh [apk]
set -uo pipefail

PKG=com.ak.grab
PORT=8766
OUT=emulator-out-tags
APK="${1:-}"
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }
note() { echo "   $*"; }
labels() { grep -oE 'text="[^"]{1,48}"' "$1" 2>/dev/null | sed 's/^text="//; s/"$//' | grep -v '^$' | paste -sd'|'; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }

if [ -n "$APK" ]; then
  adb install -r -g "$APK" > "$OUT/install.txt" 2>&1 || { echo "FAIL: could not install $APK"; cat "$OUT/install.txt"; exit 1; }
  note "installed $APK"
fi

ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=3" -c:a aac -b:a 64k "$OUT/tag-test.m4a" \
  || { echo "FAIL: no ffmpeg"; exit 1; }
( cd "$OUT" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SRV=$!
trap 'kill "$SRV" 2>/dev/null' EXIT
sleep 2
URL="http://10.0.2.2:$PORT/tag-test.m4a"

adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
for i in $(seq 1 10); do
  dump "onboarding-$i"
  TAPPED=0
  for label in "Get started" "GET STARTED" "Continue" "CONTINUE" "Next" "NEXT" "Done" "DONE" "Finish" "FINISH"; do
    B=$(python3 - "$OUT/onboarding-$i.xml" "$label" <<'ZP3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = sys.argv[2].lower()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip().lower() != want:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZP3
)
    if [ -n "$B" ]; then adb shell input tap $B >/dev/null 2>&1; TAPPED=1; sleep 4; break; fi
  done
  [ "$TAPPED" = "1" ] || break
done
sleep 3

echo "== paste the link and press the home screen's DOWNLOAD"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
dump "01-home"
FIELD=$(python3 - "$OUT/01-home.xml" <<'ZQ3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'class="android.widget.EditText"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
ZQ3
)
[ -n "$FIELD" ] || { echo "FAIL: no field"; exit 1; }
adb shell input tap $FIELD >/dev/null 2>&1
sleep 1
adb shell input text "$URL" >/dev/null 2>&1
sleep 1
adb shell input keyevent 4 >/dev/null 2>&1 || true
sleep 2
dump "02-home-with-link"
B=$(python3 - "$OUT/02-home-with-link.xml" <<'ZR3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip().upper() != 'DOWNLOAD':
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZR3
)
[ -n "$B" ] && adb shell input tap $B >/dev/null 2>&1 && note "pressed DOWNLOAD at $B"
for i in $(seq 1 12); do
  sleep 4
  dump "03-card-$i"
  grep -qi "audio only" "$OUT/03-card-$i.xml" 2>/dev/null && break
done
shot "03-card"
echo "   card labels: $(labels "$OUT/03-card-$i.xml")"

echo "== select the audio row, which nothing has ever done"
ROW=$(python3 - "$OUT/03-card-$i.xml" <<'ZS3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or 'audio only' not in t.group(1).lower():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZS3
)
if [ -n "$ROW" ]; then
  adb shell input tap $ROW >/dev/null 2>&1
  note "tapped the audio row at $ROW"
  sleep 4
  dump "04-selected"
  shot "04-selected"
  echo "   after selecting: $(labels "$OUT/04-selected.xml")"
else
  echo "FAIL: no audio row to tap"
fi

echo "== and the More options sheet, for anything with Tags in it"
B=$(python3 - "$OUT/04-selected.xml" <<'ZT3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or 'more options' not in t.group(1).lower():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZT3
)
if [ -n "$B" ]; then
  adb shell input tap $B >/dev/null 2>&1
  sleep 4
  dump "05-more-options"
  shot "05-more-options"
  echo "   more options: $(labels "$OUT/05-more-options.xml")"
fi

echo "== every label seen in every dump, for the record"
for f in "$OUT"/*.xml; do
  echo "--- $(basename "$f"): $(labels "$f")"
done

echo "== what the log says about tags"
adb logcat -d 2>/dev/null | grep -iE "tag|metadata" | tail -20 || true
echo "TAGS EXPLORE DONE"
