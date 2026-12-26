#!/usr/bin/env bash
# Frames of the shipped 3.0.71 build, for the promo video: home, the share panel, the queue with a
# download running, and settings. Full-resolution PNGs, no annotation, one device and one text scale.
#
# The old build is the one the deleted legacy-panel probe installed:
#   https://github.com/abdulrahm3nkhalil/ak-grab/releases/download/v3.0.71/AK-Grab-3.0.71-universal.apk
# Its screens are found by the text on them, not by resource ids: those belong to another version of
# the app and guessing them is how a run ends up tapping empty space.
#
# Every frame is judged before it is kept. Run 51980134937 produced four PNGs and only one of them was
# the screen it was named after: the share panel was photographed on its "this link could not be read"
# error, the queue frame was the home screen with a merge error on it, and the settings frame was the
# home screen because "settings" was never on it. A frame that is not its own screen is reported as
# FRAME BAD here, with the dump that says why, instead of being handed to a video cut.
set -u

APK="${1:?usage: legacy-frames.sh <apk>}"
PKG=com.ak.grab
OUT=emulator-out-legacy-frames
mkdir -p "$OUT"

adb() { command timeout 60 adb "$@"; }
note() { echo "$*"; }

# One size for every capture job in this repo: 1080x1920 at 420 dpi, 411dp wide, 2.625 px per dp, so a
# frame of the old build and a frame of the new one cut together inside one device frame.
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"

shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null && note "captured $1"; }

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}

# every text and content-desc on the current screen, one per line: this is what makes a failed tap
# diagnosable from the artifact instead of a guess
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

# tap the first of several candidate labels, and say which one was used
tap_any() {
  local candidate
  for candidate in "$@"; do
    if tap_text "$candidate"; then
      note "   tapped \"$candidate\""
      return 0
    fi
  done
  return 1
}

on_screen() {
  dump check
  texts check | grep -qiE "$1"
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
  tap_any "get started" "continue" "next" "allow" "done" >/dev/null 2>&1 || true
  sleep 2
done
sleep 2
dump ui-home
note "   on screen: $(texts ui-home | paste -sd'|')"
if on_screen "paste a link"; then
  shot 01-home
  note "FRAME OK 01-home"
else
  shot 01-home
  note "FRAME BAD 01-home: the home screen's own line is not on it (emulator-out/ui-home.xml)"
fi

note "== the share panel"
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" \
  -n "$PKG/.SharePanelActivity" >/dev/null 2>&1 || true
# the panel fetches the formats itself, and on a cold emulator that fetch is slow and sometimes fails
# once: poll for a real panel, press TRY AGAIN when it says it could not read the link, and only then
# photograph it - the previous run shot it 10 seconds in, on the error text
panel=no
for i in $(seq 1 20); do
  sleep 4
  dump ui-panel
  if on_screen "could not be read|couldn't be read|could not read"; then
    note "   the panel could not read the link (attempt $i)"
    tap_any "try again" >/dev/null 2>&1 || true
    continue
  fi
  if texts ui-panel | grep -qiE "^(video|audio)$"; then
    panel=yes
    break
  fi
done
sleep 3
dump ui-panel
note "   on screen: $(texts ui-panel | paste -sd'|')"
shot 02-share-panel
if [ "$panel" = "yes" ]; then
  note "FRAME OK 02-share-panel"
else
  note "FRAME BAD 02-share-panel: the panel never showed its VIDEO/AUDIO tabs (emulator-out/ui-panel.xml)"
fi

note "== the queue, with a download running"
tap_any "download best" "download" >/dev/null 2>&1 || true
# a running download is what the frame is for, so it is shot the moment a row carries a percentage -
# waiting a fixed few seconds photographed the error card that followed instead
queued=no
for i in $(seq 1 40); do
  sleep 2
  dump ui-queue
  if texts ui-queue | grep -qE "[0-9]+(\.[0-9]+)?%"; then
    queued=yes
    break
  fi
done
shot 03-queue-downloading
note "   on screen: $(texts ui-queue | paste -sd'|')"
if [ "$queued" = "yes" ]; then
  note "FRAME OK 03-queue-downloading"
else
  note "FRAME BAD 03-queue-downloading: no row ever showed a percentage (emulator-out/ui-queue.xml)"
fi

note "== settings"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
dump ui-home-again
note "   home carries: $(texts ui-home-again | paste -sd'|')"
tap_any "settings" "preferences" "gear" "more" "options" >/dev/null 2>&1 || true
sleep 4
dump ui-settings
note "   after the tap: $(texts ui-settings | paste -sd'|')"
# a settings screen is recognisable by its own section headings, not by having got there
if texts ui-settings | grep -qiE "general|appearance|download|about|theme"; then
  shot 04-settings
  note "FRAME OK 04-settings"
else
  shot 04-settings
  note "FRAME BAD 04-settings: the screen is not settings (emulator-out/ui-settings.xml)"
fi

note "== done"
ls -l "$OUT"
