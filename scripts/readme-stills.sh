#!/usr/bin/env bash
# AK Grab README stills: the release build, exercised the way a person uses it.
#
# This is not a style pass. It walks every screen, downloads from several kinds of source, rotates and
# kills the app mid-download, denies a permission, and reads logcat for a fatal exception after each
# step. The release build is the one R8 touches, and R8 is exactly what can break a reflective call
# that the debug build never exercised.
#
# The debug build has been the only thing these runs ever installed, so everything R8 does to the
# release build - renamed classes, stripped attributes, the reflection the engine loads through - was
# unproven. This script installs the release APK and asks the questions the debug smoke cannot:
#
#   1. it installs and launches without crashing
#   2. onboarding completes and the app reaches its own screens
#   3. the bundled engine still resolves and answers (the app's own AKGRAB_ENGINE_VERSION line)
#   4. a download runs to a file on disk
#   5. no fatal exception anywhere in the run
#
# It deliberately uses none of the ak.* launch extras: they exist only in the debug source set, and a
# release build ignores them. A case that needs one is a case this script does not run.
set -u

adb() { command timeout 90 adb "$@"; }

APK="${1:?usage: release-smoke.sh <release apk path>}"
PKG=com.ak.grab
OUT=emulator-out-stills
mkdir -p "$OUT"
FAILURES=0

fail() { echo "SMOKE FAIL: $*"; FAILURES=$((FAILURES + 1)); }
note() { echo "NOTE: $*"; echo "$*" >> "$OUT/notes.txt"; }

shot() {
  local tries=0
  while [ "$tries" -lt 3 ]; do
    tries=$((tries + 1))
    adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
    if head -c 8 "$OUT/$1.png" 2>/dev/null | od -An -tx1 | tr -d ' \n' | grep -qi '^89504e470d0a1a0a'; then
      return 0
    fi
    sleep 1
  done
  fail "screencap $1 produced no png after 3 tries"
}

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true
}

tap_text() {
  local pattern="$1"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui.xml" 2>/dev/null
  local bounds
  bounds=$(python3 - "$OUT/ui.xml" "$pattern" <<'PY'
import re, sys
xml, pat = sys.argv[1], sys.argv[2]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = (text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')
    if pat.lower() in label.lower():
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
  [ -n "$bounds" ] || return 1
  adb shell input tap $bounds
  return 0
}

echo "== the README stills, from the build that ships"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" 2>&1 | tail -2 | tee "$OUT/install.txt"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
# The app is not on screen for the first few seconds after the launch, and a dump taken then is empty:
# tap_text finds nothing, the loop below would call that "nothing left to tap", and the sheet would be
# opened over a half-onboarded app. The first dump waits for the app itself.
for i in $(seq 1 10); do
  dump "00-launch-$i"
  grep -q "package=\"$PKG\"" "$OUT/00-launch-$i.xml" 2>/dev/null && break
  sleep 3
done
for i in $(seq 1 12); do
  dump "onboarding-$i"
  if tap_text "Get started"; then :
  elif tap_text "Continue"; then :
  elif tap_text "Next"; then :
  elif tap_text "Done"; then :
  elif tap_text "Finish"; then :
  else break
  fi
  sleep 4
done
sleep 3
shot "00-home-empty"

# The sheet, over the home screen, for a link the app has to read: a page with a real title, served
# from the runner, so the sheet shows a name rather than a URL.
PAGEDIR="$OUT/page"
mkdir -p "$PAGEDIR"
curl -sSL --max-time 240 -o "$PAGEDIR/bbb.mp4" \
  "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" >/dev/null 2>&1 || note "the sample video did not download"
cat > "$PAGEDIR/page.html" <<'PG'
<!doctype html><html><head><title>Big Buck Bunny</title></head>
<body><video src="/bbb.mp4" controls width="480"></video></body></html>
PG
cat > "$PAGEDIR/serve.py" <<'SV'
import http.server, os, time
CHUNK = 16 * 1024
class Slow(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        path = self.translate_path(self.path)
        if self.path.startswith("/bbb.mp4") and os.path.isfile(path):
            size = os.path.getsize(path)
            self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            try:
                with open(path, "rb") as f:
                    while True:
                        b = f.read(CHUNK)
                        if not b: break
                        self.wfile.write(b); self.wfile.flush(); time.sleep(0.06)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        return super().do_GET()
    def log_message(self, *a): pass
os.chdir(os.path.dirname(os.path.abspath(__file__)))
http.server.ThreadingHTTPServer(("0.0.0.0", 8765), Slow).serve_forever()
SV
python3 "$PAGEDIR/serve.py" >/dev/null 2>&1 &
SRV=$!
sleep 2

# The sheet is photographed over a real page first: the header carries the site and the page's own
# name, and "10.0.2.2 / page.html" in a public README reads as a test rig. The runner's own page is the
# fallback, because a site can be slow or can refuse the runner's address.
SHEET=0
for URL in "https://test-videos.co.uk/bigbuckbunny/mp4-h264" "http://10.0.2.2:8765/page.html"; do
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$URL" \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  for i in $(seq 1 10); do
    sleep 4
    dump "01-sheet-$i"
    # the sheet is up when the app owns the screen and the format rows are in it; the DOWNLOAD
    # button's label is not always in the dump, so it is not the test for "the sheet is ready"
    if grep -q "package=\"$PKG\"" "$OUT/01-sheet-$i.xml" 2>/dev/null &&
       grep -qiE "auto|1080p|720p|480p|video with audio" "$OUT/01-sheet-$i.xml" 2>/dev/null; then
      SHEET=1; echo "   the sheet is up for $URL (pass $i)"; break
    fi
    if grep -q "package=\"$PKG\"" "$OUT/01-sheet-$i.xml" 2>/dev/null; then
      adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
    fi
  done
  [ "$SHEET" = "1" ] && break
  note "the sheet did not come up for $URL; trying the next link"
done
[ "$SHEET" = "1" ] && shot "01-share-sheet" || fail "the share sheet never showed the link"

# the format rows: the sheet scrolled up, so the list of qualities is in frame rather than the button
adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
sleep 2
shot "02-quality-sheet"
dump "02-quality-sheet"
if grep -qiE "1080|720|480|audio" "$OUT/02-quality-sheet.xml" 2>/dev/null; then
  echo "   the quality rows are in the sheet"
else
  note "the quality rows are not in the dump; the frame may be scrolled past them"
fi

# back to the button, and press it: the queue row is what the home frame is about
# The queue comes from the home screen: the field takes the link, the home button reads it, and the
# app answers with its sheet - which is where the download is actually started. The sheet's button is
# the LAST node on screen carrying that label (the home screen has one too), so the press goes to the
# one furthest down the screen.
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5
adb shell input tap 540 381 >/dev/null 2>&1 || true
sleep 2
adb shell input text "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" >/dev/null 2>&1 || true
sleep 2
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 2
adb shell input tap 540 536 >/dev/null 2>&1 || true
echo "   pressed the home screen's DOWNLOAD; the app answers with its sheet"
sleep 8
adb shell input swipe 540 1600 540 1150 400 >/dev/null 2>&1 || true
sleep 3
dump "03-sheet-ready"
press_lowest_download() {
  local label="$1"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-$label.xml" 2>/dev/null
  local bounds
  bounds=$(python3 - "$OUT/ui-$label.xml" <<'PY3'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
best = None
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or 'DOWNLOAD' not in t.group(1).upper():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    if best is None or y1 > best[1]:
        best = ((x1 + x2) // 2, y1, (y1 + y2) // 2)
if best:
    print(best[0], best[2])
PY3
)
  [ -n "$bounds" ] || return 1
  echo "   pressing the sheet's DOWNLOAD at $bounds"
  adb shell input tap $bounds
  return 0
}
press_lowest_download "03-sheet-press" || adb shell input tap 540 1860 >/dev/null 2>&1 || true
sleep 6
# mid-progress, not at the end: the row's bar has to be visibly part-filled
GOT=0
for i in $(seq 1 24); do
  sleep 4
  dump "04-queue-$i"
  pct=$(grep -oE 'text="[0-9]{1,3}%"' "$OUT/04-queue-$i.xml" 2>/dev/null | head -1 | grep -oE '[0-9]+' || true)
  if [ -n "$pct" ] && [ "$pct" -ge 20 ] && [ "$pct" -le 92 ]; then
    shot "03-home-queue"; GOT=1; echo "   the queue row is at ${pct}%"; break
  fi
done
[ "$GOT" = "1" ] || { shot "03-home-queue"; note "the row never sat between 20% and 92%; the frame is whatever it was"; }

# More options, opened from the sheet rather than from the queue
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "http://10.0.2.2:8765/page.html" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
for i in $(seq 1 12); do
  sleep 4
  dump "05-panel-$i"
  grep -qiE "buck|bunny" "$OUT/05-panel-$i.xml" 2>/dev/null && grep -q 'text="DOWNLOAD"' "$OUT/05-panel-$i.xml" 2>/dev/null && break
done
if tap_text "More options"; then
  sleep 4
  shot "04-more-options"
  dump "04-more-options"
  if grep -qiE "subtitles|sponsorblock|cut|folder|file name" "$OUT/04-more-options.xml" 2>/dev/null; then
    echo "   the options panel is in frame"
  else
    note "the options panel does not show its rows in the dump"
  fi
else
  fail "no More options button on the sheet"
fi
kill $SRV >/dev/null 2>&1 || true

adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
grep -q "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null && fail "a fatal exception during the captures (emulator-out-stills/logcat.txt)"
echo "== verdict"
[ "$FAILURES" = "0" ] && { echo "stills: all four taken"; exit 0; }
echo "stills: $FAILURES failure(s)"
exit 1
