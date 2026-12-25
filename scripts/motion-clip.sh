#!/bin/bash
# One short recording of the app's motion, in the order it is worth watching:
#   the AK mark typing itself in (welcome intro), the tab underline travelling between tabs,
#   a progress bar stepping with its number, and the empty library's loop running and stopping.
#
# It installs fresh on purpose: the intro's typed mark only exists on a first launch, and a run that
# inherits an installed app has nothing to record there. The recording is started before the launch
# and stopped after the last beat; the trimming happens outside, because the beats are not on a
# fixed clock.
set -u
PKG=com.ak.grab
APK="${1:?usage: motion-clip.sh <apk>}"
OUT=emulator-out-motion-clip
mkdir -p "$OUT"
adb() { command timeout 60 adb "$@"; }

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null; }

tap_text() {
  local pattern="$1" bounds
  dump ui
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
  [ -z "$bounds" ] && return 1
  adb shell input tap $bounds
  return 0
}

echo "== fresh install, so the intro's typed mark is on tape"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || { echo "install failed"; exit 1; }
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true

echo "== recording"
adb shell rm -f /sdcard/motion.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 540x960 --bit-rate 2000000 --time-limit 90 /sdcard/motion.mp4 &
REC=$!
sleep 2
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 7            # beat 1: the mark types itself in on the intro

echo "   beat 1: the typed mark"
for i in 1 2 3 4 5 6; do
  if tap_text "Get started" || tap_text "Continue" || tap_text "Next" || tap_text "Allow" || tap_text "Done"; then
    sleep 3
  else
    break
  fi
done
sleep 2

echo "   beat 2: the underline travelling"
W=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1 | cut -dx -f1)
H=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1 | cut -dx -f2)
# The tabs are only worth tapping once the app is past onboarding: on the first recording the taps
# below were eaten by the welcome pages and the underline's travel never made it onto the clip.
for i in $(seq 1 12); do
  dump ui-main
  if grep -q 'text="Downloads"' "$OUT/ui-main.xml" 2>/dev/null || grep -q 'text="Library"' "$OUT/ui-main.xml" 2>/dev/null; then
    break
  fi
  sleep 2
done
sleep 2
# 1.5s apart: the travel is 220ms, and the recording has to hold each landing long enough to read
for POS in 17 50 83 50 17; do
  adb shell input tap $(( W * POS / 100 )) $(( H - 60 )) >/dev/null 2>&1 || true
  sleep 1.5
done

echo "   beat 4 first: the empty library's loop, and it stopping when the tab is left"
adb shell input tap $(( W * 50 / 100 )) $(( H - 60 )) >/dev/null 2>&1 || true
sleep 4
adb shell input tap $(( W * 17 / 100 )) $(( H - 60 )) >/dev/null 2>&1 || true
sleep 2

echo "   beat 3: a download, so the bar steps with its number"
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
sleep 8
tap_text "DOWNLOAD" >/dev/null 2>&1 || true
sleep 20

echo "== stopping the recording"
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
sleep 3
adb pull /sdcard/motion.mp4 "$OUT/motion.mp4" > "$OUT/pull.txt" 2>&1 || true
ls -la "$OUT"
if [ -s "$OUT/motion.mp4" ]; then
  echo "MOTION CLIP: recorded $(stat -c %s "$OUT/motion.mp4") bytes"
else
  echo "MOTION CLIP FAIL: nothing was pulled"
  exit 1
fi
