#!/usr/bin/env bash
# Frames of the shipped 3.0.71 build, for the promo video: home, the share panel, the queue with a
# download running, and settings.
#
# Two runs have now taught this script what it is up against. The first photographed four screens and
# only the home one was the screen it claimed to be. The second spent twenty-nine minutes because every
# uiautomator dump waits for the window to go idle, and this app animates: with the animation scales at
# 1 a dump costs about thirty seconds, so a script that checks its work forty times takes half an hour
# and still mislabels frames. So the animation scales are pinned to zero here, the dumps are few, and
# every frame is judged before it is kept.
#
# The link is a direct MP4 from Blender's own server rather than the test-videos sample the new build
# uses: 3.0.71 carries a 2023 extractor and answers "This link could not be read" for that host, while a
# direct file needs no extractor at all.
set -u

APK="${1:?usage: legacy-frames.sh <apk>}"
PKG=com.ak.grab
OUT=emulator-out-legacy-frames
mkdir -p "$OUT"
URL="${URL:-https://download.blender.org/durian/trailer/sintel_trailer-480p.mp4}"
FALLBACK="${FALLBACK:-https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_320x180.mp4}"

adb() { command timeout 60 adb "$@"; }
note() { echo "$*"; }

# 1080x1920 at 420 dpi, the one size every capture job in this repo uses
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
# a dump waits for the window to be idle, and this app never is while it animates
adb shell settings put global window_animation_scale 0 >/dev/null 2>&1 || true
adb shell settings put global transition_animation_scale 0 >/dev/null 2>&1 || true
adb shell settings put global animator_duration_scale 0 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"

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

tap_any() {
  local c
  for c in "$@"; do
    if tap_text "$c"; then note "   tapped \"$c\""; return 0; fi
  done
  return 1
}

note "== installing $APK"
adb install -r -g "$APK" 2>&1 | tail -2
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2

note "== home"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
for i in 1 2 3; do
  tap_any "get started" "continue" "next" "allow" "done" >/dev/null 2>&1 || true
  sleep 2
done
dump ui-home
note "   home carries: $(texts ui-home | paste -sd'|')"
shot 01-home
if texts ui-home | grep -qi "paste a link"; then
  note "FRAME OK 01-home"
else
  note "FRAME BAD 01-home: the home screen's own line is not on it (emulator-out/ui-home.xml)"
fi

note "== the share panel"
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" \
  -n "$PKG/.SharePanelActivity" >/dev/null 2>&1 || true
panel=no
for i in $(seq 1 10); do
  sleep 6
  dump ui-panel
  if texts ui-panel | grep -qiE "could not be read|could not read"; then
    note "   the panel could not read the link (attempt $i)"
    if [ "$i" = "4" ] && [ "$URL" != "$FALLBACK" ]; then
      note "   trying the fallback link"
      URL="$FALLBACK"
      adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" \
        -n "$PKG/.SharePanelActivity" >/dev/null 2>&1 || true
      sleep 6
      continue
    fi
    tap_any "try again" >/dev/null 2>&1 || true
    continue
  fi
  if texts ui-panel | grep -qiE "^(video|audio)$|download"; then panel=yes; break; fi
done
sleep 2
dump ui-panel
note "   the panel carries: $(texts ui-panel | paste -sd'|')"
shot 02-share-panel
if [ "$panel" = "yes" ]; then
  note "FRAME OK 02-share-panel"
else
  note "FRAME BAD 02-share-panel: the panel never showed a format (emulator-out/ui-panel.xml)"
fi

note "== the queue, with a download running"
tap_any "download best" "download" >/dev/null 2>&1 || true
queued=no
for i in $(seq 1 25); do
  sleep 3
  dump ui-queue
  if texts ui-queue | grep -qE "[0-9]+([.,][0-9]+)?%"; then queued=yes; break; fi
done
shot 03-queue-downloading
note "   the queue carries: $(texts ui-queue | paste -sd'|')"
if [ "$queued" = "yes" ]; then
  note "FRAME OK 03-queue-downloading"
else
  note "FRAME BAD 03-queue-downloading: no row ever showed a percentage (emulator-out/ui-queue.xml)"
fi

note "== where settings lives: the three rows the home screen offers"
# The home screen of 3.0.71 carries OPTIONS, LIBRARY and ABOUT and no gear anywhere, so the settings
# screen has to be found rather than assumed. Each candidate is opened, its texts are logged, and a
# frame is kept from it, so one run answers where it is even when the answer is "none of these".
for CAND in "library" "options" "about"; do
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
  sleep 8
  if tap_any "$CAND"; then
    sleep 4
    dump "ui-candidate-$CAND"
    note "   $CAND leads to: $(texts "ui-candidate-$CAND" | paste -sd'|')"
    shot "04-candidate-$CAND"
  else
    note "   there is no \"$CAND\" on the home screen"
  fi
done

note "== done"
ls -l "$OUT"
