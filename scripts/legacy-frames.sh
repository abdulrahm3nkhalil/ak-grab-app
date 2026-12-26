#!/usr/bin/env bash
# Frames of the shipped 3.0.71 build, for the promo video: home, the share panel, the queue with a
# download running, and settings. Full-resolution PNGs, no annotation, one device and one text scale.
#
# The old build is the one the deleted legacy-panel probe installed:
#   https://github.com/abdulrahm3nkhalil/ak-grab/releases/download/v3.0.71/AK-Grab-3.0.71-universal.apk
# Its screens are found by the text on them, not by resource ids: those belong to another version of
# the app and guessing them is how a run ends up tapping empty space.
set -u

APK="${1:?usage: legacy-frames.sh <apk>}"
PKG=com.ak.grab
OUT=emulator-out-legacy-frames
mkdir -p "$OUT"

adb() { command timeout 60 adb "$@"; }
note() { echo "$*"; }

# The emulator boots at 320x640, which is nobody's phone and nobody's promo frame: run 51978742359
# produced four correct screens at 320x640. These are the numbers every other capture job in this repo
# runs at - 1080x1920 at 420 dpi, 411dp wide, 2.625 px per dp - because the promo cuts between the old
# build and the new one inside one device frame, and two different aspect ratios make the phone change
# shape at the cut. Set before anything is installed, so the app lays itself out once at the right size.
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null && note "captured $1"; }

# tap the first node whose text or content-desc matches the pattern, case-insensitively
tap_text() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > /tmp/legacy-ui.xml 2>/dev/null
  local xy
  xy=$(python3 - "$1" <<'PY'
import re, sys
pat = sys.argv[1].lower()
try:
    data = open('/tmp/legacy-ui.xml', encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).lower()
    if pat in label:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            sys.exit(0)
sys.exit(1)
PY
)
  [ -n "${xy:-}" ] || return 1
  adb shell input tap $xy >/dev/null 2>&1
  return 0
}

note "== installing $APK"
adb install -r -g "$APK" 2>&1 | tail -2
adb shell settings put global window_animation_scale 1
adb shell settings put global transition_animation_scale 1
adb shell settings put global animator_duration_scale 1
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2

note "== home"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 10
# a first-run flow on 3.0.71 has its own pages; step through whatever is in the way
for i in 1 2 3 4; do
  tap_text "get started" >/dev/null 2>&1 || tap_text "continue" >/dev/null 2>&1 || tap_text "next" >/dev/null 2>&1 || true
  sleep 2
done
sleep 2
shot 01-home

note "== the share panel"
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" \
  -n "$PKG/.SharePanelActivity" >/dev/null 2>&1 || true
sleep 10
shot 02-share-panel

note "== the queue, with a download running"
tap_text "download" >/dev/null 2>&1 || true
sleep 6
shot 03-queue-downloading

note "== settings"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
tap_text "more" >/dev/null 2>&1 || true
sleep 3
tap_text "settings" >/dev/null 2>&1 || true
sleep 4
shot 04-settings

note "== done"
ls -l "$OUT"
