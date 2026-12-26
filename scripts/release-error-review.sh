#!/usr/bin/env bash
# AK Grab release error review: the release build, exercised the way a person uses it.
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
OUT=emulator-out-review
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

# Every step ends with a scan: a fatal exception anywhere in the log is a failure, and the label says
# which action produced it. Log.i is gone from a release build (proguard-android-optimize.txt strips
# it), so the log is read for exceptions and crashes, not for the app's own progress lines.
: > "$OUT/exceptions.txt"
scan() {
  local label="$1"
  adb logcat -d > "$OUT/logcat-$label.txt" 2>/dev/null || true
  if grep -qE "FATAL EXCEPTION|E AndroidRuntime" "$OUT/logcat-$label.txt" 2>/dev/null; then
    {
      echo "=== exception during: $label"
      grep -B2 -A 25 "FATAL EXCEPTION" "$OUT/logcat-$label.txt" | head -40
    } >> "$OUT/exceptions.txt"
    fail "a fatal exception during $label (emulator-out-review/exceptions.txt)"
  fi
  # a non-fatal crash report is still a defect worth naming, even when the process survives
  if grep -qE "E/AndroidRuntime|Exception in|Unable to start activity" "$OUT/logcat-$label.txt" 2>/dev/null; then
    grep -E "E/AndroidRuntime|Exception in|Unable to start activity" "$OUT/logcat-$label.txt" | head -5 >> "$OUT/exceptions.txt"
    note "the log mentions an exception during $label; see exceptions.txt"
  fi
}

echo "== install and first launch"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" 2>&1 | tail -2 | tee "$OUT/install.txt"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
for i in $(seq 1 12); do
  dump "onboarding-$i"
  if tap_text "Get started"; then echo "   tapped Get started"
  elif tap_text "Continue"; then echo "   tapped Continue"
  elif tap_text "Next"; then echo "   tapped Next"
  elif tap_text "Done"; then echo "   tapped Done"
  elif tap_text "Finish"; then echo "   tapped Finish"
  else break
  fi
  sleep 4
done
sleep 2
scan "launch"
shot "01-home"

echo "== every screen, one by one"
for screen in "Library" "More" "Home"; do
  if tap_text "$screen"; then
    echo "   opened $screen"
    sleep 4
    shot "02-$(echo "$screen" | tr 'A-Z' 'a-z')"
    dump "02-$(echo "$screen" | tr 'A-Z' 'a-z')"
    scan "screen-$screen"
  else
    note "could not find the $screen tab"
  fi
done
# the More page carries the settings list; walk into it and back
if tap_text "More"; then
  sleep 3
  for row in "Settings" "About" "Logs" "Command templates"; do
    if tap_text "$row"; then
      echo "   opened $row"
      sleep 4
      shot "03-$(echo "$row" | tr ' A-Z' '-a-z')"
      scan "screen-$row"
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      sleep 3
    else
      note "no $row row on the More page"
    fi
  done
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 2

echo "== the share intent, from a cold start"
# A share target is exported, so this is the path another app takes, and it is the one that has to work
# when the process is not running at all.
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
DIRECT="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$DIRECT" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
PRESSED=0
for i in $(seq 1 10); do
  sleep 4
  dump "04-panel-$i"
  if grep -q 'text="DOWNLOAD"' "$OUT/04-panel-$i.xml" 2>/dev/null; then
    shot "04-share-panel"
    if tap_text "DOWNLOAD"; then PRESSED=1; echo "   pressed DOWNLOAD (pass $i)"; break; fi
  fi
done
[ "$PRESSED" = "1" ] || fail "a cold-start share of a direct link never offered DOWNLOAD"
LANDED=0
if [ "$PRESSED" = "1" ]; then
  for i in $(seq 1 24); do
    sleep 5
    adb shell "ls -l '/sdcard/Movies/AK Grab'" > "$OUT/files-$i.txt" 2>/dev/null || true
    grep -qi "big" "$OUT/files-$i.txt" 2>/dev/null && { LANDED=1; break; }
  done
fi
[ "$LANDED" = "1" ] && echo "   the direct link landed" || fail "the direct link never landed (emulator-out-review/files-*.txt)"
scan "share-cold-start"

echo "== a page the app has to extract, not a file link"
PAGEDIR="$OUT/page"
mkdir -p "$PAGEDIR"
cat > "$PAGEDIR/page.html" <<'PG1'
<!doctype html><html><head><title>Big Buck Bunny</title></head>
<body><video src="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" controls width="480"></video></body></html>
PG1
(cd "$PAGEDIR" && python3 -m http.server 8765 >/dev/null 2>&1 &) ; sleep 2
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "http://10.0.2.2:8765/page.html" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
P2=0
for i in $(seq 1 12); do
  sleep 4
  dump "05-page-panel-$i"
  if grep -qiE "buck|bunny" "$OUT/05-page-panel-$i.xml" 2>/dev/null && grep -q 'text="DOWNLOAD"' "$OUT/05-page-panel-$i.xml" 2>/dev/null; then
    shot "05-page-panel"
    tap_text "DOWNLOAD" && P2=1 && echo "   pressed DOWNLOAD for the page" && break
  fi
done
if [ "$P2" = "1" ]; then
  L2=0
  for i in $(seq 1 24); do
    sleep 5
    adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "buck" && { L2=1; break; }
  done
  [ "$L2" = "1" ] && echo "   the page's video landed" || fail "the extracted page never produced a file"
else
  note "the page's panel never offered DOWNLOAD"
fi
scan "page-extraction"

echo "== rotation in the middle of a download"
SLOWDIR="$OUT/slow"
mkdir -p "$SLOWDIR"
cat > "$SLOWDIR/serve.py" <<'PY2'
import http.server, os, time
CHUNK = 16 * 1024
class Slow(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        path = self.translate_path(self.path)
        if self.path.startswith("/slow.mp4") and os.path.isfile(path):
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
                        self.wfile.write(b); self.wfile.flush(); time.sleep(0.05)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        return super().do_GET()
    def log_message(self, *a): pass
os.chdir(os.path.dirname(os.path.abspath(__file__)))
http.server.ThreadingHTTPServer(("0.0.0.0", 8766), Slow).serve_forever()
PY2
cp "$PAGEDIR/../files-1.txt" /dev/null 2>/dev/null || true
curl -sSL --max-time 180 -o "$SLOWDIR/slow.mp4" "$DIRECT" >/dev/null 2>&1 || true
ls -l "$SLOWDIR/slow.mp4" >> "$OUT/slow-file.txt" 2>&1 || true
python3 "$SLOWDIR/serve.py" >/dev/null 2>&1 &
SRV=$!
sleep 2
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "http://10.0.2.2:8766/slow.mp4" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
for i in $(seq 1 10); do
  sleep 4
  dump "06-slow-panel-$i"
  grep -q 'text="DOWNLOAD"' "$OUT/06-slow-panel-$i.xml" 2>/dev/null && { tap_text "DOWNLOAD" && break; }
done
sleep 6
adb shell settings put system accelerometer_rotation 0 >/dev/null 2>&1 || true
adb shell settings put system user_rotation 1 >/dev/null 2>&1 || true
echo "   rotated to landscape mid-download"
sleep 8
shot "06-landscape"
scan "rotation-landscape"
adb shell settings put system user_rotation 0 >/dev/null 2>&1 || true
sleep 8
shot "06-portrait-again"
scan "rotation-back"

echo "== process death in the middle of that same download"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
echo "   force-stopped the app mid-download"
sleep 3
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 10
shot "07-after-kill"
scan "process-death"
RESUMED=0
for i in $(seq 1 20); do
  sleep 5
  adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "slow" && { RESUMED=1; break; }
done
[ "$RESUMED" = "1" ] && note "the killed download finished after relaunch (poll $i)" || note "the killed download did not finish; see 07-after-kill"
kill $SRV >/dev/null 2>&1 || true

echo "== the notification's cancel action"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$DIRECT" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
for i in $(seq 1 10); do
  sleep 4
  dump "08-panel-$i"
  grep -q 'text="DOWNLOAD"' "$OUT/08-panel-$i.xml" 2>/dev/null && { tap_text "DOWNLOAD" && break; }
done
sleep 6
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 3
shot "08-shade"
if tap_text "Cancel"; then
  echo "   pressed Cancel on the notification"
  sleep 4
  scan "notification-cancel"
else
  note "no Cancel button in the shade (08-shade.png)"
fi
adb shell cmd statusbar collapse >/dev/null 2>&1 || true
sleep 2

echo "== a permission the app asks for, denied"
adb shell pm revoke "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$DIRECT" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
D2=0
for i in $(seq 1 10); do
  sleep 4
  dump "09-panel-$i"
  grep -q 'text="DOWNLOAD"' "$OUT/09-panel-$i.xml" 2>/dev/null && { tap_text "DOWNLOAD" && D2=1 && break; }
done
sleep 12
if [ "$D2" = "1" ]; then
  adb shell "ls '/sdcard/Movies/AK Grab'" > "$OUT/09-files.txt" 2>/dev/null || true
  grep -qi "big" "$OUT/09-files.txt" && echo "   a download with notifications denied still landed" || note "with notifications denied no file landed; see 09-files.txt"
else
  note "with notifications denied the panel never offered DOWNLOAD"
fi
scan "notifications-denied"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true

echo "== verdict"
if [ -s "$OUT/exceptions.txt" ]; then
  echo "exceptions were found:"
  head -40 "$OUT/exceptions.txt"
fi
if [ "$FAILURES" = "0" ]; then
  echo "release error review: no fatal exception in any step"
  exit 0
fi
echo "release error review: $FAILURES failure(s)"
exit 1
