#!/usr/bin/env bash
# A manual check, not a gate: does a real song's lyrics come back?
#
# The smoke proves the lyrics sheet opens and behaves when no provider can answer, because a gate must
# not depend on a third party. What it cannot prove is the thing a person actually cares about - that a
# real track returns lyrics. So this runs once, on a real link, with the network up, and photographs
# what the sheet shows. It is not part of any gate and its failure does not block anything; it exists
# so the answer to "does it work on a real song" is a screenshot with a song named on it.
set -uo pipefail

APK="${1:?usage: lyrics-manual.sh <apk>}"
PKG=com.ak.grab
OUT="${OUT:-emulator-out-lyrics-manual}"
SONG_URL="${SONG_URL:-https://www.youtube.com/watch?v=dQw4w9WgXcQ}"
SONG_NAME="Rick Astley - Never Gonna Give You Up"
mkdir -p "$OUT"
: > "$OUT/notes.txt"

note() { echo "$*" | tee -a "$OUT/notes.txt"; }
fail() { note "LYRICS MANUAL FAIL: $*"; }

command -v adb >/dev/null 2>&1 || { echo "no adb on PATH"; exit 1; }
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed"

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null; }

adb shell settings put global window_animation_scale 1.0 >/dev/null 2>&1 || true
adb shell settings put global transition_animation_scale 1.0 >/dev/null 2>&1 || true
adb shell settings put global animator_duration_scale 1.0 >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12

# through onboarding, whatever the pages ask for
for i in $(seq 1 8); do
  dump "onboard-$i"
  TAP=$(python3 scripts/ui-match.py "$OUT/onboard-$i.xml" "Get started" 2>/dev/null) || TAP=""
  [ -z "$TAP" ] && TAP=$(python3 scripts/ui-match.py "$OUT/onboard-$i.xml" "Next" 2>/dev/null) || true
  [ -z "$TAP" ] && break
  adb shell input tap $TAP >/dev/null 2>&1
  sleep 3
done

# the real link, shared the way a person shares one
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$SONG_URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || fail "the share intent did not start"

PANEL=""
for i in $(seq 1 20); do
  sleep 5
  dump "panel-$i"
  if grep -q 'text="DOWNLOAD"' "$OUT/panel-$i.xml" 2>/dev/null; then
    PANEL="$OUT/panel-$i.xml"
    break
  fi
  # a network fetch on a cold runner is slow; the panel says it is working and fills in later
  grep -q 'text="AUDIO ONLY"' "$OUT/panel-$i.xml" 2>/dev/null && PANEL="$OUT/panel-$i.xml"
done
if [ -z "$PANEL" ]; then
  note "the panel never showed a DOWNLOAD button for $SONG_NAME - the runner may not be able to reach YouTube"
  shot 01-no-panel
  exit 0
fi
note "the panel opened for $SONG_NAME"
shot 01-panel

# the audio side of the card carries the Lyrics chip
AUDIO=$(python3 scripts/ui-match.py "$PANEL" "AUDIO ONLY" 2>/dev/null) || AUDIO=""
if [ -n "$AUDIO" ]; then
  adb shell input tap $AUDIO >/dev/null 2>&1 || true
  sleep 4
  dump panel-audio
  shot 02-audio-group
fi

CHIP=$(python3 scripts/ui-match.py "$OUT/panel-audio.xml" "Lyrics" 2>/dev/null) || CHIP=""
if [ -z "$CHIP" ]; then
  CHIP=$(python3 scripts/ui-match.py "$PANEL" "Lyrics" 2>/dev/null) || CHIP=""
fi
if [ -z "$CHIP" ]; then
  note "no Lyrics chip on the audio card for $SONG_NAME - this is the finding, and it is not about lyrics"
  exit 0
fi
adb shell input tap $CHIP >/dev/null 2>&1 || fail "the Lyrics chip did not take the tap"
note "tapped the Lyrics chip at $CHIP"

# the provider needs a moment, and a song that is not in lrclib takes two providers to answer
for i in $(seq 1 12); do
  sleep 5
  dump "sheet-$i"
  shot "03-sheet-$i"
  if grep -q 'lyrics_list\|lyrics_message' "$OUT/sheet-$i.xml" 2>/dev/null; then
    if ! grep -q 'text="No lyrics found"' "$OUT/sheet-$i.xml" 2>/dev/null; then
      break
    fi
  fi
done

FINAL=$(ls -1 "$OUT"/sheet-*.xml 2>/dev/null | sort -V | tail -1)
if [ -z "$FINAL" ]; then
  note "the sheet never produced a dump"
  exit 0
fi
python3 - "$FINAL" <<'Z9KQ' | tee -a "$OUT/notes.txt"
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
labels = [t.strip() for t in re.findall(r'text="([^"]*)"', data) if t.strip()]
print("LYRICS MANUAL: %d labels on the sheet" % len(labels))
for label in labels[:25]:
    print("   %s" % label)
Z9KQ
note "what the sheet showed is in $OUT/sheet-*.png and the labels above"
