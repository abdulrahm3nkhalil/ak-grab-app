#!/usr/bin/env bash
# One download on an empty folder, twice: once from a page the app has to extract, once from a direct
# file link. Everything the run says about the name each one lands with is kept.
#
# The question is narrow: does the first download of a title land as "Title.mp4" or "Title (1).mp4",
# and which step in the app produced the number. Both paths are here because the only place the number
# has been seen is a page extraction, and a direct link on a clean install has never shown it.
#
# Usage: scripts/name-probe.sh [apk]
set -uo pipefail

PKG=com.ak.grab
PORT=8767
OUT=emulator-out-name
APK="${1:-}"
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }
note() { echo "   $*"; }

FAILED=0
NUMBERED=0

if [ -n "$APK" ]; then
  [ -f "$APK" ] || { echo "FAIL: no apk at $APK"; exit 1; }
  adb install -r -g "$APK" > "$OUT/install.txt" 2>&1 || { echo "FAIL: could not install $APK"; cat "$OUT/install.txt"; exit 1; }
  # adb exits non-zero on a refused install, so this is belt and braces - and it costs nothing to
  # require the installer's own word as well.
  grep -q "Success" "$OUT/install.txt" || { echo "FAIL: the installer did not say Success"; cat "$OUT/install.txt"; exit 1; }
  note "installed $APK"
fi

echo "== build a sample video and serve it with a page"
PAGE="$OUT/page"
mkdir -p "$PAGE"
ffmpeg -v error -y -f lavfi -i "testsrc=size=320x240:rate=15:duration=6" -f lavfi -i "sine=frequency=440:duration=6" \
  -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$PAGE/name_probe.mp4" > "$OUT/ffmpeg.txt" 2>&1 \
  || { echo "FAIL: could not build the sample video"; cat "$OUT/ffmpeg.txt"; exit 1; }
cat > "$PAGE/page.html" <<'HTML'
<!doctype html><html><head><title>Name Probe</title></head>
<body><video src="/name_probe.mp4" controls width="320"></video></body></html>
HTML
( cd "$PAGE" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SERVER=$!
trap 'kill "$SERVER" 2>/dev/null' EXIT
sleep 2
curl -sf "http://127.0.0.1:$PORT/page.html" >/dev/null || { echo "FAIL: the page is not being served"; exit 1; }
curl -sf "http://127.0.0.1:$PORT/name_probe.mp4" >/dev/null || { echo "FAIL: the video is not being served"; exit 1; }

press_lowest_download() {
  # The panel's DOWNLOAD opens the download sheet, and the sheet's own DOWNLOAD sits below the fold
  # until the sheet is scrolled: a single dump that finds nothing is not a sheet without a button.
  # The sheet is nudged up between attempts, and the lowest DOWNLOAD on screen is the one that starts
  # the download.
  local label="$1" attempt bounds
  # A page has to be read before its formats exist, so the button can take most of a minute to
  # appear; a direct link answers in a second. Fifteen attempts at five seconds covers both.
  for attempt in $(seq 1 15); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-$label-$attempt.xml" 2>/dev/null
    bounds=$(python3 - "$OUT/ui-$label-$attempt.xml" <<'XY9'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text or 'DOWNLOAD' not in text.group(1).upper():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    if best is None or y1 > best[1]:
        best = (x1, y1, x2, y2)
if best:
    x1, y1, x2, y2 = best
    print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
XY9
)
    if [ -n "$bounds" ]; then
      adb shell input tap $bounds >/dev/null 2>&1
      note "pressed DOWNLOAD at $bounds (attempt $attempt)"
      return 0
    fi
    adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
    sleep 5
  done
  return 1
}

probe_one() {
  local label="$1" url="$2" found="" i
  echo "== $label: empty the folder and record it"
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  adb shell "rm -rf '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab'" >/dev/null 2>&1 || true
  adb shell "ls -la '/sdcard/Movies/AK Grab' 2>&1" | tr -d '\r' > "$OUT/folder-before-$label.txt" 2>&1 || true
  cat "$OUT/folder-before-$label.txt"

  echo "== $label: download it once from $url"
  adb logcat -c >/dev/null 2>&1 || true
  adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$url" \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
  if ! press_lowest_download "$label"; then
    echo "FAIL: $label never showed a DOWNLOAD button"
    FAILED=1
    return 0
  fi

  echo "== $label: wait for a file to land"
  # The first press opens the sheet; the sheet's own button starts the download. So while nothing has
  # landed, a DOWNLOAD still on screen is pressed again - that is the second press, not an app change.
  for i in $(seq 1 60); do
    sleep 5
    found=$(adb shell "ls '/sdcard/Movies/AK Grab' 2>/dev/null" | tr -d '\r' | grep -i '\.mp4$' | head -1)
    [ -n "$found" ] && break
    if [ $((i % 2)) -eq 0 ]; then
      press_lowest_download "$label-wait-$i" || true
    fi
  done
  adb shell "ls -la '/sdcard/Movies/AK Grab' 2>&1" | tr -d '\r' > "$OUT/folder-after-$label.txt" 2>&1 || true
  echo "--- the folder after the $label download"
  cat "$OUT/folder-after-$label.txt"

  adb logcat -d > "$OUT/logcat-$label.txt" 2>&1 || true
  echo "--- the worker's own lines about moving and publishing"
  grep -E "AKMOVE|AKGRAB_MOVE|AKWORK|AKDOWN|AKINFO|AKMETA" "$OUT/logcat-$label.txt" | tail -40 || true
  echo "--- what the download itself said"
  grep -E "\[download\]|\[ExtractAudio\]|\[Merger\]|\[Metadata\]|Destination" "$OUT/logcat-$label.txt" | tail -30 || true

  if [ -z "$found" ]; then
    echo "FAIL: nothing landed for $label in five minutes"
    FAILED=1
    return 0
  fi
  echo "   landed: $found"
  # Only the duplicate suffixes count. "Big Buck Bunny (2008).mp4" is a title, not a defect, and a
  # check that called it one would be wrong on every real video with a year in its name.
  case "$found" in
    *" (1)."*|*" (2)."*|*" (3)."*|*" (4)."*|*" (5)."*|*" (6)."*|*" (7)."*|*" (8)."*|*" (9)."*)
      echo "RESULT: $label landed as '$found' - numbered"
      NUMBERED=1
      ;;
    *)
      echo "RESULT: $label kept its own name: $found"
      ;;
  esac
}

probe_one "page" "http://10.0.2.2:$PORT/page.html"
probe_one "direct" "http://10.0.2.2:$PORT/name_probe.mp4"

echo "== verdict"
if [ "$FAILED" = "1" ]; then
  echo "FAIL: at least one path did not produce a file"
  exit 1
fi
if [ "$NUMBERED" = "1" ]; then
  echo "RESULT: a first download on an empty folder came out numbered"
  exit 2
fi
echo "RESULT: both paths kept their own name on an empty folder"
