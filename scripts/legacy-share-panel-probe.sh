#!/usr/bin/env bash
# Does the share panel take the emulator down, or is it only our build?
#
# Installs a given APK unchanged, launches the same share intent the audit uses, and reports
# whether the device is still there afterwards. Run with the shipped 3.0.71 build to find out
# whether the environment is at fault, and with a build under test to compare like for like.
set -u

APK="${1:?usage: legacy-share-panel-probe.sh <apk path> <share activity>}"
ACTIVITY="${2:?usage: legacy-share-panel-probe.sh <apk path> <share activity>}"
PKG=com.ak.grab
OUT=emulator-out-legacy
mkdir -p "$OUT"
NOTES="$OUT/notes.txt"
: > "$NOTES"

# same cap as the other harness scripts: a dead device must not look like a slow one
adb() { command timeout 60 adb "$@"; }

note() { echo "$*" | tee -a "$NOTES"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null && note "screenshot $1 captured" || note "screencap failed: $1"; }

note "== installing $APK"
adb install -r -g "$APK" 2>&1 | tee -a "$NOTES"
adb shell dumpsys package "$PKG" 2>/dev/null | grep -m1 versionName | tee -a "$NOTES" || true
sleep 5
shot 01-installed

note "== launching the app once, so a first-run crash is not mistaken for the panel"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 8
shot 02-app-launched
adb shell input keyevent 3 >/dev/null 2>&1
sleep 3

note "== the share panel, same intent as the audit"
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" \
  -n "$PKG/$ACTIVITY" 2>&1 | tee -a "$NOTES"
sleep 12
shot 03-share-panel

adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb shell cat /sdcard/ui.xml > "$OUT/ui-share-panel.xml" 2>/dev/null
if [ -s "$OUT/ui-share-panel.xml" ]; then
  note "RESULT: the device is alive after the share panel"
  if grep -q 'text="Adjust download"' "$OUT/ui-share-panel.xml"; then
    note "RESULT: the panel is on screen (found Adjust download)"
  else
    note "RESULT: device alive but the panel markers are not in the dump"
  fi
  python3 - "$OUT/ui-share-panel.xml" <<'PY' >> "$NOTES" 2>&1 || true
import re, sys
d = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
print('texts on screen: ' + ' | '.join(t for t in re.findall(r'text="([^"]+)"', d) if t.strip())[:600])
PY
else
  note "RESULT: NO UI DUMP. The device stopped answering at the share panel."
fi

note "== done"
exit 0
