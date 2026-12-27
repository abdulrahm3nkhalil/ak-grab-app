#!/usr/bin/env bash
# One download, on an empty folder, and everything the run says about the name it lands with.
#
# The question is narrow: does the first download of a title land as "Title.mp4" or "Title (1).mp4",
# and which step in the app produced the number. So this makes one download, and keeps the folder
# listing before and after, the worker's own move and publish lines, and the notification's title.
#
# Usage: scripts/name-probe.sh [apk]
set -uo pipefail

PKG=com.ak.grab
PORT=8767
OUT=emulator-out-name
URL="http://10.0.2.2:$PORT/page.html"
APK="${1:-}"
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }
note() { echo "   $*"; }

if [ -n "$APK" ]; then
  [ -f "$APK" ] || { echo "FAIL: no apk at $APK"; exit 1; }
  adb install -r -g "$APK" >/dev/null 2>&1 || { echo "FAIL: could not install $APK"; exit 1; }
  note "installed $APK"
fi

echo "== serve a page with a name nothing has downloaded"
PAGE="$OUT/page"
mkdir -p "$PAGE"
ffmpeg -v error -y -f lavfi -i "testsrc=size=320x240:rate=15:duration=6" -f lavfi -i "sine=frequency=440:duration=6" \
  -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$PAGE/name_probe.mp4" 2>/dev/null \
  || { echo "FAIL: could not build the sample video"; exit 1; }
cat > "$PAGE/page.html" <<'HTML'
<!doctype html><html><head><title>Name Probe</title></head>
<body><video src="/name_probe.mp4" controls width="320"></video></body></html>
HTML
( cd "$PAGE" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SERVER=$!
trap 'kill "$SERVER" 2>/dev/null' EXIT
sleep 2
curl -sf "http://127.0.0.1:$PORT/page.html" >/dev/null || { echo "FAIL: the page is not being served"; exit 1; }

echo "== empty the folder and record it"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
adb shell "rm -rf '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab'" >/dev/null 2>&1 || true
adb shell "ls -la '/sdcard/Movies/AK Grab' 2>&1" | tr -d '\r' > "$OUT/folder-before.txt" 2>&1 || true
cat "$OUT/folder-before.txt"

echo "== download it once"
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true

# tap DOWNLOAD from the panel, reading its bounds from a dump rather than guessing
PRESSED=0
for i in $(seq 1 12); do
  sleep 4
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-panel-$i.xml" 2>/dev/null
  BOUNDS=$(python3 - "$OUT/ui-panel-$i.xml" <<'PY'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if text and text.group(1).strip().upper() == 'DOWNLOAD':
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
  if [ -n "$BOUNDS" ]; then
    read -r X Y <<< "$BOUNDS"
    adb shell input tap "$X" "$Y" >/dev/null 2>&1
    PRESSED=1
    note "pressed DOWNLOAD at $X,$Y on pass $i"
    break
  fi
done
[ "$PRESSED" = "1" ] || { echo "FAIL: the panel never showed a DOWNLOAD button"; exit 1; }

echo "== wait for a file to land"
FOUND=""
for i in $(seq 1 60); do
  sleep 5
  FOUND=$(adb shell "ls '/sdcard/Movies/AK Grab' 2>/dev/null" | tr -d '\r' | grep -i '\.mp4$' | head -1)
  [ -n "$FOUND" ] && break
done

adb shell "ls -la '/sdcard/Movies/AK Grab' 2>&1" | tr -d '\r' > "$OUT/folder-after.txt" 2>&1 || true
echo "--- the folder after the download"
cat "$OUT/folder-after.txt"

adb logcat -d > "$OUT/logcat.txt" 2>&1 || true
echo "--- the worker's own lines about moving and publishing"
grep -E "AKMOVE|AKGRAB_MOVE|AKWORK|AKDOWN|AKINFO|AKMETA" "$OUT/logcat.txt" | tail -40 || true
echo "--- what the download itself said"
grep -E "\[download\]|\[ExtractAudio\]|\[Merger\]|\[Metadata\]|Destination" "$OUT/logcat.txt" | tail -30 || true
echo "--- the notification's title"
grep -E "android.title|android.text" "$OUT/logcat.txt" | tail -10 || true

[ -n "$FOUND" ] || { echo "FAIL: nothing landed in seven minutes"; exit 1; }

echo "== what the name is"
echo "   landed: $FOUND"
case "$FOUND" in
  *" ("*")"*|*" (1)"*|*" (2)"*)
    echo "RESULT: the first download on an empty folder is named '$FOUND'"
    exit 2
    ;;
esac
echo "RESULT: the first download kept its own name: $FOUND"
