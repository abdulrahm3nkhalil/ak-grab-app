#!/usr/bin/env bash
# One continuous recording of the new build doing the thing the app is for, for the promo video:
# a link goes into the home field, the quality sheet opens and a 1080p row is chosen, the queue row
# appears and its bar fills, and the finished file shows up in the library with its size.
#
# Recorded on the same device as every other capture in this repo - 1080x1920 at 420 dpi, text scale
# 1.0 - so the stills and the motion cut together. No harness overlay and no debug text is drawn: the
# app is launched with no extras at all, and nothing here types into the app beyond the link.
#
# The file is small on purpose. A clip of a queue sitting at 0% is not a demonstration, so the link is
# a 5MB 1080p ten-second file that finishes inside the recording.
set -u

APK="${1:?usage: promo-loop.sh <apk> [url]}"
URL="${2:-https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_5MB.mp4}"
PKG=com.ak.grab
OUT=emulator-out-promo
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }
note() { echo "$*"; }
stamp() { echo "[$(date -u +%H:%M:%S)] $*"; }

adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
adb shell settings put global window_animation_scale 1 >/dev/null 2>&1 || true
adb shell settings put global transition_animation_scale 1 >/dev/null 2>&1 || true
adb shell settings put global animator_duration_scale 1 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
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

# tap the first node whose text or content-desc contains the pattern, case-insensitively
tap_text() {
  local pattern="$1" xy
  dump tap
  xy=$(python3 - "$OUT/tap.xml" "$pattern" <<'PY'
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
)
  [ -n "${xy:-}" ] || return 1
  adb shell input tap $xy >/dev/null 2>&1
  return 0
}

# the link field is the only editable box on the home screen
tap_field() {
  local xy
  dump field
  xy=$(python3 - "$OUT/field.xml" <<'PY'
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
)
  if [ -z "${xy:-}" ]; then
    # no EditText node: the field's own placeholder is the next best thing, and it is only ever on the
    # field
    tap_text "paste a link" >/dev/null 2>&1 || return 1
    return 0
  fi
  adb shell input tap $xy >/dev/null 2>&1
  return 0
}

on_screen() {
  dump check
  texts check | grep -qiE "$1"
}

# the system notification prompt covers the page while it is up, and the walk cannot move until it is
# answered: tapping its own Allow button is the only thing that dismisses it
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

note "== installing $APK"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || { note "install failed"; exit 1; }

note "== getting past onboarding, with the camera off"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
for i in $(seq 1 12); do
  answer_notification || true
  if tap_text "Get started"; then sleep 3; continue; fi
  if tap_text "Continue"; then sleep 3; continue; fi
  if tap_text "Next"; then sleep 3; continue; fi
  if tap_text "Finish"; then sleep 3; continue; fi
  if on_screen "paste a link"; then break; fi
  sleep 2
done
sleep 2
dump home-before
note "   home carries: $(texts home-before | paste -sd'|')"
if ! on_screen "paste a link"; then
  note "PROMO FAIL: the app is not on its home screen, so there is nothing to record (emulator-out/home-before.xml)"
  exit 1
fi

note "== recording"
adb shell rm -f /sdcard/promo.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 1080x1920 --bit-rate 24000000 --time-limit 180 /sdcard/promo.mp4 &
REC=$!
sleep 2
stamp "recording started"

# 1. the link goes into the home field
if tap_field; then
  stamp "tapped the link field"
else
  note "PROMO FAIL: no editable field on the home screen (emulator-out/field.xml)"
fi
sleep 1
adb shell input text "$URL" >/dev/null 2>&1 || true
stamp "typed the link"
sleep 1
adb shell input keyevent 4 >/dev/null 2>&1 || true    # the keyboard down, so the sheet is not filmed behind it
sleep 1

# 2. the sheet opens on its own once the formats arrive
# the button is found by its word, not by a coordinate: 540,1802 is where it sits inside the sheet, and
# the home screen's own button is somewhere else entirely
if tap_text "DOWNLOAD"; then stamp "pressed DOWNLOAD on home"; else
  note "PROMO FAIL: no DOWNLOAD button on the home screen (emulator-out/tap.xml)"
  stamp "pressed nothing"
fi
panel=no
for i in $(seq 1 25); do
  sleep 2
  dump panel
  if texts panel | grep -qiE "could not be read|could not read|error"; then
    note "   the sheet reported an error, pressing TRY AGAIN"
    tap_text "try again" >/dev/null 2>&1 || true
    continue
  fi
  if texts panel | grep -qE "1080|2160|720|480"; then panel=yes; break; fi
done
note "   the sheet carries: $(texts panel | paste -sd'|')"
stamp "the sheet is up (panel=$panel)"
# 3. a 1080p row, then the sheet's own DOWNLOAD
if tap_text "1080" >/dev/null 2>&1; then stamp "chose the 1080p row"; else stamp "no 1080p row, taking the first format"; tap_text "video" >/dev/null 2>&1 || true; fi
sleep 1
if tap_text "DOWNLOAD"; then stamp "pressed DOWNLOAD on the sheet"; else stamp "no DOWNLOAD on the sheet"; fi

# 4. the queue row, with its bar filling: filmed while it runs, not after
queued=no
for i in $(seq 1 20); do
  sleep 1
  dump queue
  if texts queue | grep -qE "[0-9]+(\.[0-9]+)?%"; then queued=yes; break; fi
done
stamp "the queue row is up (queued=$queued)"
sleep 5

# 5. the finished file in the library, with its size
tap_text "Library" >/dev/null 2>&1 || true
stamp "on the library"
landed=no
for i in $(seq 1 60); do
  sleep 2
  dump library
  if texts library | grep -qiE "[0-9]+(\.[0-9])? ?(MB|GB|KB)"; then landed=yes; break; fi
done
note "   the library carries: $(texts library | paste -sd'|')"
stamp "the file is in the library (landed=$landed)"
sleep 3

adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
sleep 3
adb pull /sdcard/promo.mp4 "$OUT/promo.mp4" > "$OUT/pull.txt" 2>&1 || true
if [ -s "$OUT/promo.mp4" ]; then
  note "PROMO CLIP: recorded $(stat -c %s "$OUT/promo.mp4") bytes"
else
  note "PROMO FAIL: nothing was pulled"
fi
# the settings screen, for the stills: taken after the recording stops, so it is not in the clip
note "== settings, for the stills"
tap_text "More" >/dev/null 2>&1 || true
sleep 3
tap_text "Settings" >/dev/null 2>&1 || true
sleep 4
dump settings
note "   settings carries: $(texts settings | paste -sd'|')"
shot settings
if texts settings | grep -qiE "general|appearance|download|about|theme|language"; then
  note "FRAME OK settings"
else
  note "FRAME BAD settings: the screen is not settings (emulator-out-promo/settings.xml)"
fi

if [ "$panel" = "yes" ] && [ "$queued" = "yes" ] && [ "$landed" = "yes" ]; then
  note "PROMO OK: sheet, queue and library all happened inside the recording"
else
  note "PROMO INCOMPLETE: panel=$panel queued=$queued landed=$landed - see the dumps in emulator-out-promo"
fi
ls -l "$OUT"
