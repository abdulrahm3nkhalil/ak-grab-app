#!/bin/bash
# One short recording of the app's motion, in the order it is worth watching:
#   the AK mark typing itself in (welcome intro), the tab underline travelling between tabs,
#   a progress bar stepping with its number, and the empty library's loop running and stopping.
#
# It installs fresh on purpose: the intro's typed mark only exists on a first launch, and a run that
# inherits an installed app has nothing to record there.
#
# Two recordings, not one. On this emulator the welcome flow takes about 45 seconds, so a single
# recording of a fresh launch is three quarters onboarding and the main-screen beats land in its last
# few seconds or not at all - four attempts in a row produced clips with no tab travel on them while
# the app's own log showed the travel running. So the intro gets its own short recording at launch,
# onboarding happens with the camera off, and the three main-screen beats are recorded on their own.
set -u
PKG=com.ak.grab
APK="${1:?usage: motion-clip.sh <apk>}"
OUT=emulator-out-motion-clip
mkdir -p "$OUT"
adb() { command timeout 60 adb "$@"; }

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null; }

# The frame timings, measured on the device rather than argued about from a recording. The app logs
# one line per animation frame to AKMOTION (only when launched with ak.trace=true), and gfxinfo is
# the platform's own count of the frames it drew and threw away - the app cannot see the ones it was
# never given, so the two together are what "it feels heavy" gets answered with.
gfx_reset() { adb shell dumpsys gfxinfo "$PKG" reset >/dev/null 2>&1; }
gfx_read() {
  adb shell dumpsys gfxinfo "$PKG" > "$OUT/gfx-$1.txt" 2>&1
  grep -E "Total frames rendered|Janky frames|50th percentile|90th percentile|95th percentile|99th percentile|Number Missed Vsync|Number Slow UI thread|Number Slow issue draw commands" "$OUT/gfx-$1.txt" | sed 's/^ *//' | sed "s/^/GFX $1 /" || true
}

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

echo "== recording 1: the typed mark, which only exists at a fresh launch"
adb shell rm -f /sdcard/motion-intro.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 720x1280 --bit-rate 16000000 --time-limit 40 /sdcard/motion-intro.mp4 &
INTRO_REC=$!
sleep 2
adb logcat -c >/dev/null 2>&1 || true
gfx_reset
# launched with the trace on, so every animation frame reports its own timestamp
adb shell am start -n "$PKG/.MainActivity" --ez ak.trace true >/dev/null 2>&1 || true
sleep 9            # beat 1: the mark types itself in on the intro
gfx_read mark
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
sleep 3
adb pull /sdcard/motion-intro.mp4 "$OUT/motion-intro.mp4" > "$OUT/pull-intro.txt" 2>&1 || true
if [ -s "$OUT/motion-intro.mp4" ]; then
  echo "MOTION INTRO: recorded $(stat -c %s "$OUT/motion-intro.mp4") bytes"
else
  echo "MOTION INTRO: nothing was pulled"
fi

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
echo "== recording 2: the main-screen beats, with the onboarding behind the camera"
adb shell rm -f /sdcard/motion.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 720x1280 --bit-rate 16000000 --time-limit 120 /sdcard/motion.mp4 &
REC=$!
sleep 2

# The tab items do not span the width: on cb07ec1 the dump put Home at x 286..455, Library at
# 455..624 and More at 624..793 on a 1080px screen, so the percentage taps this used to do (17% = 183,
# 83% = 896) landed beside the bar and changed nothing. The AKMOTION log proved it: the only travel it
# recorded had from == to, a move to the tab that was already selected. The labels are tapped where
# the dump says they are, and any sheet covering the bar is dismissed first.
# No blind BACK: on the main screen BACK leaves the app, and the recording that followed two BACK
# presses started on the launcher with the app nowhere on it. A sheet is only worth dismissing if the
# dump says one is there, and the tab labels are what actually decides it.
dump ui-before-tabs
if ! grep -q 'content-desc="Library"' "$OUT/ui-before-tabs.xml" 2>/dev/null && ! grep -q 'text="Library"' "$OUT/ui-before-tabs.xml" 2>/dev/null; then
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
fi
gfx_reset
for TAB in "Library" "More" "Home" "Library" "Home"; do
  tap_text "$TAB" >/dev/null 2>&1 || true
  sleep 2
done
gfx_read underline

echo "   beat 3: the empty library's loop, and it stopping when the tab is left"
# the tab labels again, not percentages: the items do not span the width, and a tap beside the bar
# leaves the app on the tab it was already showing
tap_text "Library" >/dev/null 2>&1 || true
sleep 4
tap_text "Home" >/dev/null 2>&1 || true
sleep 2

echo "   beat 4: a download, so the bar steps with its number"
# last on purpose: it is the longest beat, and a machine that restarts late in a recording should cost
# the download and not the three short beats before it
# ak.trace rides on this intent too: the share sheet is a second entry point, and without the extra it
# used to clear the trace that the launch had turned on, so the progress beat logged nothing
adb shell am start -a android.intent.action.SEND -t text/plain \
  --ez ak.trace true \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
sleep 8
gfx_reset
tap_text "DOWNLOAD" >/dev/null 2>&1 || true
sleep 3
# the emulator's network reports itself metered, so the warning is correct to appear and the press has
# to answer it, or the download never starts and the progress beat films nothing
dump ui-motion-mobile-data
if grep -q "You are on mobile data" "$OUT/ui-motion-mobile-data.xml" 2>/dev/null; then
  echo "   the mobile data warning appeared, answering Download anyway"
  tap_text "Download anyway" >/dev/null 2>&1 || true
fi
# wait for the beat to actually start rather than for a fixed 20 seconds: fetching the formats and
# starting the engine on a cold emulator can take longer than that, and the run then filmed nothing and
# reported the progress beat as missing - which reads as a broken animation
# and say which of the two failures it was: a press that started no download at all, or a download
# that started and emitted no progress. Without that the run reports "the animation is broken" for
# both, and they are different bugs in different places.
waited=0
worker=no
while [ "$waited" -lt 150 ]; do
  if adb logcat -d 2>/dev/null | grep -q "AKGRAB_WORK: start"; then worker=yes; fi
  if adb logcat -d -s AKMOTION:D 2>/dev/null | grep -q "AKMOTION.*progress "; then
    echo "   the progress beat started after ${waited}s"
    break
  fi
  sleep 5
  waited=$((waited + 5))
done
echo "   worker started=$worker after ${waited}s"
if [ "$worker" = "no" ]; then
  echo "   the press started no download, so the missing progress frames are the press, not the bar"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-motion-after-press.xml" 2>/dev/null || true
fi
# two frames is what the timing check needs, and they arrive with the download's own updates
sleep 12
gfx_read progress

echo "== the app's own frame timings"
adb logcat -d -s AKMOTION:D > "$OUT/motion-timing.txt" 2>&1 || true
for BEAT in mark underline progress; do
  N=$(grep -c "^.*AKMOTION.*$BEAT " "$OUT/motion-timing.txt" 2>/dev/null || true)
  echo "TIMING $BEAT frames=$N"
done
grep -o "AKMOTION.*" "$OUT/motion-timing.txt" | head -5 || true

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
