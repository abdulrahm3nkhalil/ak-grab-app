#!/usr/bin/env bash
# AK Grab options audit: one More options entry at a time.
#
# The question this answers is not "does the sheet open" but "what does this entry actually
# do to the file". Each case sets ONE entry, downloads, and then reads the result off the
# device: the MediaStore row for name and folder, and the written file itself for subtitles
# and for a cut's duration.
#
# The first run of this script is an explorer: it opens each entry's screen and keeps the ui
# dump and a screenshot, so the selectors in the cases below are taken from the app rather
# than guessed. Where a case cannot run yet it says so and does not pretend to have passed.
set -u
adb() { command timeout 60 adb "$@"; }
APK="${1:?usage: options-audit.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-options
mkdir -p "$OUT"
NOTES="$OUT/notes.txt"
: > "$NOTES"
FAILURES=0
URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"

note() { echo "$*" | tee -a "$NOTES"; }
fail() { note "OPTIONS FAIL: $*"; FAILURES=$((FAILURES + 1)); }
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
    label = (text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')
    if pat.lower() in label.lower():
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x = (int(b.group(1)) + int(b.group(3))) // 2
            y = (int(b.group(2)) + int(b.group(4))) // 2
            print(x, y)
            break
PY
)
  [ -n "$bounds" ] || return 1
  adb shell input tap $bounds >/dev/null 2>&1
  return 0
}

media_row() {
  adb shell content query --uri content://media/external/downloads \
    --projection _display_name:relative_path:date_added 2>/dev/null | tr -d '\r' | tail -3
}

note "== installing $APK"
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed, see install.txt"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || fail "could not launch"
sleep 12
for i in $(seq 1 8); do
  if tap_text "Get started"; then sleep 3; continue; fi
  if tap_text "Next"; then sleep 3; continue; fi
  if tap_text "Finish"; then sleep 3; continue; fi
  break
done
sleep 3

# What the entries are, from the app rather than from the design: open the panel once and read
# the More options line, then open More options itself and keep every screen it shows.
open_panel() {
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$URL" -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8; do
    adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -q "com.ak.grab/.receiver.ShareActivity" && break
    sleep 2
  done
  sleep 6
}

note "== the panel's own view of the entries"
open_panel
dump ui-panel
shot 01-panel
if grep -q "More options" "$OUT/ui-panel.xml" 2>/dev/null; then
  note "More options row is on the panel"
else
  fail "no More options row on the panel"
fi

note "== opening More options"
tap_text "More options" || fail "could not tap More options"
sleep 5
shot 02-more-options
dump ui-more-options
if grep -q "bottom_sheet_ok\|OK" "$OUT/ui-more-options.xml" 2>/dev/null; then
  note "the More options sheet opened"
else
  fail "the More options sheet did not open"
fi

# Each entry is its own screen behind the sheet's tabs; the tab labels are read from the dump
# rather than assumed, so a rename shows up as a missing entry instead of a wrong tap.
for TAB in Subtitles Cut "File name" Folder SponsorBlock; do
  if tap_text "$TAB"; then
    sleep 4
    SAFE=$(echo "$TAB" | tr ' A-Z' '_a-z')
    dump "ui-entry-$SAFE"
    shot "03-entry-$SAFE"
    note "entry '$TAB' opened, ui-entry-$SAFE.xml kept"
  else
    note "entry '$TAB' is not a tab in this build"
  fi
done

note "== what this run proves"
note "the entries above are screens, not behaviour: the behaviour cases (file name reaching MediaStore, folder honoured, subtitle written, cut range applied) are the next step and are not claimed here"

echo "OPTIONS: $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
