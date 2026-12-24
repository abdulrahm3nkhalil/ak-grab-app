#!/usr/bin/env bash
# AK Grab permission audit.
#
# Runs the app on a clean emulator with NOTHING granted, then answers three questions
# with observed behaviour instead of with the manifest:
#
#   1. which permission rows does onboarding actually show on Android 14
#   2. can the app write a file where its downloads go, with no permission granted
#   3. does the share panel open over another app without SYSTEM_ALERT_WINDOW
#
# Nothing is granted before the probes. run-as works because the APK is debuggable, so the
# write probes run with the app's own uid and the app's own scoped-storage rules.
set -u

# Every adb call gets a hard cap. A wedged emulator, or an app that stops answering
# uiautomator, otherwise hangs the job until its timeout and tells us nothing.
adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: permission-audit.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-perms
mkdir -p "$OUT"
NOTES="$OUT/notes.txt"
: > "$NOTES"
FAILURES=0

note() { echo "$*" | tee -a "$NOTES"; }
fail() { note "AUDIT FAIL: $*"; FAILURES=$((FAILURES + 1)); }
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || note "screencap failed: $1"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null; }

tap_text() {
  local pattern="$1"
  dump ui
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
    clickable = 'clickable="true"' in tag
    labels = [x for x in [(text.group(1) if text else ''), (desc.group(1) if desc else '')] if x]
    # exact label first, then clickable nodes only: a substring match once tapped "Adjust download"
    # instead of the Download button and the run looked like a broken download
    if not any(l.strip().lower() == pat.strip().lower() for l in labels):
        continue
    if not clickable:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
PY
)
  [ -z "$bounds" ] && return 1
  adb shell input tap $bounds
  return 0
}

echo "== waiting for device"
adb wait-for-device
BOOTED=""
for i in $(seq 1 60); do
  BOOTED=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$BOOTED" = "1" ] && break
  sleep 2
done
[ "${BOOTED:-}" = "1" ] || fail "emulator did not finish booting"

echo "== installing $APK"
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed, see $OUT/install.txt"

echo "== recording what the package asks for and what it has been granted"
adb shell dumpsys package "$PKG" > "$OUT/dumpsys-package.txt" 2>/dev/null || true
for P in SYSTEM_ALERT_WINDOW MANAGE_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE READ_EXTERNAL_STORAGE \
         POST_NOTIFICATIONS READ_MEDIA_VIDEO READ_MEDIA_AUDIO; do
  L=$(adb shell appops get "$PKG" "$P" 2>/dev/null | tr -d '\r')
  note "appops $P: ${L:-<none>}"
done
note "--- declared permissions in the installed package:"
adb shell dumpsys package "$PKG" 2>/dev/null | grep -E "android.permission\.[A-Z_]+" \
  | grep -E "requested permissions|granted=true|^\s+android" | head -40 >> "$NOTES" || true

adb logcat -c || true

# Stream the device log to the host from here on. When the emulator dies mid-audit, an
# on-device logcat dump dies with it; this file survives and says what the app did last.
command timeout 1800 adb logcat -v time > "$OUT/logcat-live.txt" 2>&1 &
LOGCAT_PID=$!

# a real phone's resolution, so what the audit screenshots is what a person sees
adb shell wm size 1080x2400 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
sleep 3

echo "== launching with nothing granted"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || fail "could not launch"
sleep 15
[ -n "$(adb shell pidof "$PKG" | tr -d '\r')" ] || fail "app is not running after launch"
shot 01-launch

echo "== walking onboarding, screenshotting every screen"
for i in $(seq 1 12); do
  shot "02-onboarding-$i"
  dump "ui-onboarding-$i"
  if tap_text "Get started"; then note "step $i: Get started"
  elif tap_text "Next"; then note "step $i: Next"
  elif tap_text "Continue"; then note "step $i: Continue"
  elif tap_text "Done"; then note "step $i: Done"
  elif tap_text "Finish"; then note "step $i: Finish"
  elif tap_text "Allow"; then note "step $i: Allow"
  elif tap_text "Skip"; then note "step $i: Skip"
  else note "step $i: nothing to tap"; break
  fi
  sleep 4
done
sleep 3
shot 03-after-onboarding

echo "== what the onboarding permission screen offered"
for f in "$OUT"/ui-onboarding-*.xml; do
  [ -e "$f" ] || continue
  ROWS=$(python3 - "$f" <<'PY'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
texts = [t for t in re.findall(r'text="([^"]+)"', data)]
print(" | ".join(texts[:14]))
PY
)
  note "$(basename "$f"): $ROWS"
done

echo "== MediaStore before the download, as the system sees it"
adb shell content query --uri content://media/external/downloads --projection _display_name:relative_path 2>/dev/null | tail -5 | tee -a "$NOTES" || true
adb shell content query --uri content://media/external/video/media --projection _display_name:relative_path 2>/dev/null | tail -5 | tee -a "$NOTES" || true
# note: a run-as shell does not carry the app's storage access on API 34, so a write probe from
# outside the app proves nothing either way. The download below is the real probe.

echo "== share panel over another app, with no overlay permission"
adb shell am start -a android.settings.SETTINGS >/dev/null 2>&1
sleep 6
shot 04-settings-foreground
panel_up() {
  adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' \
    | grep -E "topResumedActivity|ResumedActivity" | grep -q "com.ak.grab/.receiver.ShareActivity"
}
send_share_intent() {
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" \
    -n "$PKG/.receiver.ShareActivity" >> "$OUT/share-intent.txt" 2>&1
}
# The panel is the thing under test, so the audit waits for the activity by name instead of
# sleeping a fixed time and hoping. When it does not come up, the intent is sent once more and
# every am start is kept, so a red run says whether the system refused the start or the app
# dropped it. This step lost that race twice on builds whose panel opened fine in the smoke job.
: > "$OUT/share-intent.txt"
send_share_intent
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  panel_up && break
  sleep 2
done
if ! panel_up; then
  note "the share panel did not start on the first intent; sending it once more"
  send_share_intent
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    panel_up && break
    sleep 2
  done
fi
sleep 3
shot 05-share-panel-over-settings
dump ui-share-panel
for attempt in 1 2 3; do
  if grep -qiE "download|ak grab" "$OUT/ui-share-panel.xml" 2>/dev/null; then break; fi
  sleep 4
  dump ui-share-panel
done
RESUMED=$(adb shell dumpsys activity activities 2>/dev/null | grep -m3 -E "ResumedActivity|topResumedActivity" | tr -d '\r')
note "resumed after share intent: $RESUMED"
if grep -qi "ShareActivity" <<< "$RESUMED"; then
  note "share panel took the foreground as an activity"
else
  note "share panel did not come to the foreground"
fi
if grep -qiE "ak grab|download" "$OUT/ui-share-panel.xml" 2>/dev/null; then
  note "share panel content is on screen over Settings"
else
  note "share panel text not found in the ui dump"
fi
OVL=$(adb shell appops get "$PKG" SYSTEM_ALERT_WINDOW 2>/dev/null | tr -d '\r')
note "overlay appop while the panel is open: ${OVL:-<none>}"

echo "== a real download, started from the share panel with nothing granted"
# the panel is already open from the previous step; tap its download button and let the engine run
# the button sits at the bottom of one scrolling sheet now: bring it into view first
adb shell input swipe 540 1800 540 900 400 >/dev/null 2>&1
sleep 2
adb shell input swipe 540 1800 540 900 400 >/dev/null 2>&1
sleep 2
adb logcat -c >/dev/null 2>&1
if tap_text "Download"; then
  note "tapped Download in the share panel without touching any group"
else
  note "no Download button found in the share panel"
fi
sleep 45
shot 06-after-download-tap
dump ui-after-download

echo "== which group the download came from"
GROUP=$(adb logcat -d 2>/dev/null | grep -m1 "AKGRAB_GROUP" | tr -d '\r')
note "group line: ${GROUP:-<none>}"
case "$GROUP" in
  *"group=1"*) note "default was Auto and best (video group), as designed" ;;
  "") note "no group line: the download path was never entered" ;;
  *) fail "default download did not come from Auto and best: $GROUP" ;;
esac

echo "== did anything land, and where"
LANDED=$(adb shell content query --uri content://media/external/video/media --projection _display_name 2>/dev/null | grep -c "_display_name" || true)
LANDED2=$(adb shell content query --uri content://media/external/downloads --projection _display_name 2>/dev/null | grep -c "_display_name" || true)
if [ "${LANDED:-0}" -gt 0 ] || [ "${LANDED2:-0}" -gt 0 ]; then
  note "a MediaStore item exists after the download attempt"
else
  fail "no MediaStore item appeared: the download did not complete with every permission denied"
fi

echo "--- MediaStore video items:" | tee -a "$NOTES"
adb shell content query --uri content://media/external/video/media --projection _display_name:relative_path 2>/dev/null | tail -5 | tee -a "$NOTES" || true
echo "--- MediaStore downloads items:" | tee -a "$NOTES"
adb shell content query --uri content://media/external/downloads --projection _display_name:relative_path 2>/dev/null | tail -5 | tee -a "$NOTES" || true
echo "--- /sdcard/Download listing:" | tee -a "$NOTES"
adb shell ls -l /sdcard/Download/ 2>&1 | tail -8 | tee -a "$NOTES" || true
echo "--- app staging folder:" | tee -a "$NOTES"
adb shell "run-as $PKG ls -R /data/data/$PKG/files 2>/dev/null | head -30" | tee -a "$NOTES" || true

adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
grep -iE "EACCES|Permission denied|EROFS" "$OUT/logcat.txt" > "$OUT/permission-errors.txt" 2>/dev/null || true
note "--- permission errors in logcat:"
cat "$OUT/permission-errors.txt" >> "$NOTES" 2>/dev/null || true

if grep -qE "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null; then
  grep -A 25 "FATAL EXCEPTION" "$OUT/logcat.txt" > "$OUT/crash.txt" || true
  fail "a crash appeared in logcat, see $OUT/crash.txt"
fi

kill "$LOGCAT_PID" 2>/dev/null || true

echo "== the panel again, this time with the app already open"
# The cold share survives; the smoke job, which opens the app first, dies at the same panel. If a
# share into a live app process is what goes wrong, that is a real user path and it has to be
# measured here rather than guessed at from two jobs that differ in more than one way.
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 10
shot 07-app-open-before-share
adb shell input keyevent 3 >/dev/null 2>&1
sleep 3
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" \
  -n "$PKG/.receiver.ShareActivity" > "$OUT/share-intent-warm.txt" 2>&1
sleep 10
shot 08-share-panel-warm
dump ui-share-panel-warm
if [ -s "$OUT/ui-share-panel-warm.xml" ]; then
  note "RESULT: the panel opened into a running app and the device survived"
else
  note "RESULT: the device stopped answering when a share opened the panel in a running app"
fi

echo "== done"
ls -l "$OUT"
if [ "$FAILURES" -ne 0 ]; then
  echo "AUDIT: $FAILURES failure(s)"
  exit 1
fi
echo "AUDIT: completed"
