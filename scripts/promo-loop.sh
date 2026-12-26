#!/usr/bin/env bash
# One continuous recording of the new build doing the thing the app is for, for the promo video:
# a link goes into the home field, the quality sheet opens and a 1080p row is chosen, the queue row
# appears and its bar fills, and the finished file shows up in the library.
#
# Two takes have already failed here, and both for the same reason: uiautomator dump waits for the
# window to be idle, and while the app animates it never is, so a dump during a recording either costs
# half a minute or comes back empty - which is what "the sheet carries: " with nothing after it meant.
# So the run happens twice. First a rehearsal with the animations off, which taps its way through the
# flow and writes down every coordinate and how long each step took. Then the take: the app is put back
# on a fresh home screen, the animations are turned on, the camera starts, and the recorded coordinates
# are replayed with the measured waits. Nothing measures anything while the camera is running.
#
# The file is small on purpose. A clip of a queue sitting at 0% is not a demonstration, so the link is a
# 5MB 1080p ten-second file that finishes inside the recording.
set -u

APK="${1:?usage: promo-loop.sh <apk> [url]}"
URL="${2:-https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_5MB.mp4}"
PKG=com.ak.grab
OUT=emulator-out-promo
PLAN="$OUT/plan.txt"
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }
note() { echo "$*"; }
stamp() { echo "[$(date -u +%H:%M:%S)] $*"; }

adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"

animations() {  # 0 = off, 1 = on
  adb shell settings put global window_animation_scale "$1" >/dev/null 2>&1 || true
  adb shell settings put global transition_animation_scale "$1" >/dev/null 2>&1 || true
  adb shell settings put global animator_duration_scale "$1" >/dev/null 2>&1 || true
}

shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null && note "captured $1"; }

dump() {
  command timeout 25 adb shell uiautomator dump --compressed /sdcard/ui.xml >/dev/null 2>&1
  command timeout 25 adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}

texts() {
  python3 - "$OUT/${1}.xml" <<'PY'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
seen = []
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    for attr in ('text', 'content-desc'):
        v = re.search(attr + r'="([^"]*)"', tag)
        if v and v.group(1).strip() and v.group(1).strip() not in seen:
            seen.append(v.group(1).strip())
for s in seen:
    print(s)
PY
}

# find the centre of the first node whose text or content-desc contains the pattern
find_xy() {
  python3 - "$OUT/${1}.xml" "$2" <<'PY'
import re, sys
xml, pat = sys.argv[1], sys.argv[2].lower()
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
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
}

find_field() {
  python3 - "$OUT/${1}.xml" <<'PY'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'EditText' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
sys.exit(1)
PY
}

answer_notification() {
  local xy
  dump notif
  grep -q "to send you notifications" "$OUT/notif.xml" 2>/dev/null || return 1
  xy=$(python3 - "$OUT/notif.xml" <<'PY'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip() != 'Allow':
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
sys.exit(1)
PY
)
  [ -n "${xy:-}" ] || return 1
  note "   answering the notification prompt at $xy"
  adb shell input tap $xy >/dev/null 2>&1
  sleep 2
  return 0
}

# tap a label, once, with a fresh dump
tap_label() {
  local pattern="$1" xy
  dump "tap-$2"
  xy=$(find_xy "tap-$2" "$pattern") || return 1
  adb shell input tap $xy >/dev/null 2>&1
  return 0
}

note "== installing $APK"
animations 0
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || { note "PROMO FAIL: install failed"; exit 1; }

note "== the rehearsal: find every tap and time every wait"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
for i in $(seq 1 12); do
  answer_notification || true
  if tap_label "Get started" "gs"; then sleep 3; continue; fi
  if tap_label "Continue" "cont"; then sleep 3; continue; fi
  if tap_label "Next" "next"; then sleep 3; continue; fi
  if tap_label "Finish" "fin"; then sleep 3; continue; fi
  dump home
  texts home | grep -qi "paste a link" && break
  sleep 2
done
sleep 2
dump home
note "   home carries: $(texts home | paste -sd'|')"
if ! texts home | grep -qi "paste a link"; then
  note "PROMO FAIL: the app is not on its home screen (emulator-out/home.xml)"
  exit 1
fi
FIELD=$(find_field home) || FIELD=""
HOME_DL=$(find_xy home "download") || HOME_DL=""
LIB=$(find_xy home "library") || LIB=""
note "   field at ${FIELD:-none}, DOWNLOAD at ${HOME_DL:-none}, Library at ${LIB:-none}"
if [ -z "$FIELD" ] || [ -z "$HOME_DL" ]; then
  note "PROMO FAIL: the home screen has no field or no DOWNLOAD button (emulator-out/home.xml)"
  exit 1
fi

# open the sheet and find the 1080p row and the sheet's own DOWNLOAD, and time how long the sheet takes
adb shell input tap $FIELD >/dev/null 2>&1
sleep 1
adb shell input text "$URL" >/dev/null 2>&1 || true
sleep 1
adb shell input keyevent 4 >/dev/null 2>&1 || true
sleep 1
SHEET_WAIT=0
adb shell input tap $HOME_DL >/dev/null 2>&1
for i in $(seq 1 40); do
  sleep 2
  SHEET_WAIT=$((SHEET_WAIT + 2))
  dump sheet
  # not by a resolution number: the link itself carries "1080" in its file name, so the first take
  # "found" a 1080p row in the text field it had just typed into and tapped the field again
  if texts sheet | grep -qE "AUTO · BEST|AUDIO ONLY|More options"; then break; fi
done
note "   the sheet carries: $(texts sheet | paste -sd'|')"
ROW=$(find_xy sheet "1080p") || ROW=$(find_xy sheet "mp4") || ROW=$(find_xy sheet "video with audio") || ROW=""
SHEET_DL=$(find_xy sheet "download") || SHEET_DL=""
note "   the sheet took ${SHEET_WAIT}s, the 1080p row is at ${ROW:-none}, its DOWNLOAD at ${SHEET_DL:-none}"
if [ -z "$ROW" ] || [ -z "$SHEET_DL" ]; then
  note "PROMO FAIL: the sheet never showed a format row (emulator-out/sheet.xml)"
  exit 1
fi
printf 'FIELD=%s\nHOME_DL=%s\nLIB=%s\nROW=%s\nSHEET_DL=%s\nSHEET_WAIT=%s\n' \
  "$FIELD" "$HOME_DL" "$LIB" "$ROW" "$SHEET_DL" "$SHEET_WAIT" > "$PLAN"

note "== the take"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 8
dump take-home
texts take-home | grep -qi "paste a link" || note "   note: the take does not start on the home screen"
animations 1
adb shell rm -f /sdcard/promo.mp4 >/dev/null 2>&1 || true
# 60 seconds of ceiling and a take that stops itself around thirty: the first two takes at 1080x1920
# with a 180-second limit took the emulator down with them ("device not found" on the pull, and every
# dump after it empty). A short take at the same size is the same clip with a fraction of the buffer.
# 720x1280, which is the size the motion-clip job records at on this same emulator and survives. Two
# takes at 1080x1920 took the emulator down with them - "device not found" on the read-back both times -
# and a clip that exists at 720x1280 beats a perfect one that never gets written.
adb shell screenrecord --size 720x1280 --bit-rate 16000000 --time-limit 60 /sdcard/promo.mp4 &
REC=$!
sleep 3
stamp "recording started"
adb shell input tap $FIELD >/dev/null 2>&1
sleep 1
stamp "tapped the link field"
adb shell input text "$URL" >/dev/null 2>&1 || true
sleep 1
stamp "typed the link"
adb shell input keyevent 4 >/dev/null 2>&1 || true
sleep 1
adb shell input tap $HOME_DL >/dev/null 2>&1
stamp "pressed DOWNLOAD on home"
sleep $((SHEET_WAIT + 2))
adb shell input tap $ROW >/dev/null 2>&1
stamp "chose the 1080p row"
sleep 2
adb shell input tap $SHEET_DL >/dev/null 2>&1
stamp "pressed DOWNLOAD on the sheet"
sleep 10
if [ -n "$LIB" ]; then adb shell input tap $LIB >/dev/null 2>&1; fi
stamp "on the library"
sleep 6
stamp "stopping"
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
sleep 4
PROMO_FAILED=0
if ! adb shell ls -l /sdcard/promo.mp4 > "$OUT/recorded-file.txt" 2>&1; then
  note "PROMO FAIL: the emulator was gone before the recording could be read back (emulator-out/recorded-file.txt)"
  PROMO_FAILED=1
fi
adb pull /sdcard/promo.mp4 "$OUT/promo.mp4" > "$OUT/pull.txt" 2>&1 || true
if [ -s "$OUT/promo.mp4" ]; then
  note "PROMO CLIP: recorded $(stat -c %s "$OUT/promo.mp4") bytes"
else
  note "PROMO FAIL: nothing was pulled (emulator-out/pull.txt)"
  PROMO_FAILED=1
fi

note "== the library and the settings still, with the camera off"
animations 0
sleep 2
dump library
note "   the library carries: $(texts library | paste -sd'|')"
shot library
tap_label "More" "more" >/dev/null 2>&1 || true
sleep 3
tap_label "Settings" "settings" >/dev/null 2>&1 || true
sleep 4
dump settings
note "   settings carries: $(texts settings | paste -sd'|')"
shot settings
if texts settings | grep -qiE "general|appearance|download|about|theme|language"; then
  note "FRAME OK settings"
else
  note "FRAME BAD settings: the screen is not settings (emulator-out/settings.xml)"
fi

ls -l "$OUT"

# A job that recorded nothing used to conclude success: on run 52004642686 the emulator was gone
# before the file could be pulled, pull.txt said so, and the run went green with an 8 KB artifact of
# empty dumps. The recording is the only reason this job exists, so its absence is a failure.
if [ "$PROMO_FAILED" != "0" ]; then
  echo "PROMO FAIL: no clip was produced"
  exit 1
fi
echo "PROMO CLIP: $(stat -c %s "$OUT/promo.mp4") bytes"
