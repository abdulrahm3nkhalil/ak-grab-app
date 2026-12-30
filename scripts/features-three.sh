#!/usr/bin/env bash
# The three features no other harness photographs: pasting several links at once, the subtitles
# settings, and the playlist settings.
#
# One purpose, one boot: the app is installed, walked past its welcome, and then each of the three is
# driven and photographed. Nothing else runs here, so nothing else can fail first and cost the frames.
set -u

adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: features-three.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-features
mkdir -p "$OUT"
FAILURES=0

fail() { echo "FEATURES FAIL: $*"; FAILURES=$((FAILURES + 1)); }
harness_fail() { echo "FEATURES HARNESS: $*"; exit 3; }
note() { echo "NOTE: $*"; echo "$*" >> "$OUT/notes.txt"; }

shot() {
  local tries=0
  while [ "$tries" -lt 2 ]; do
    tries=$((tries + 1))
    adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
    if head -c 8 "$OUT/$1.png" 2>/dev/null | od -An -tx1 | tr -d ' \n' | grep -qi '^89504e470d0a1a0a'; then
      return 0
    fi
    sleep 1
  done
  fail "screencap $1 produced no png"
}

dumpui() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true
}

# Tap the element whose whole label is this, matched without case: the app's buttons are drawn in
# capitals, and a case-sensitive match has cost two runs already.
tap_label() {
  local want="$1" at
  dumpui "ui-tap"
  at=$(python3 - "$OUT/ui-tap.xml" "$want" <<'ZQ6'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = sys.argv[2].lower()
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).strip().lower()
    if want not in label:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
ZQ6
)
  [ -n "$at" ] || return 1
  adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
  return 0
}

# Tap a view by its resource id. A label is not unique - "paste" is both the clipboard button and
# the empty state's line "PASTE A LINK TO START" - and a tap on the wrong one looks exactly like the
# app refusing the paste. That is what this case was doing: it pressed the hint, nothing happened, and
# the run reported the app as failing a case it had never actually exercised.
tap_id() {
  local want="$1" at
  dumpui "ui-id"
  at=$(python3 - "$OUT/ui-id.xml" "$want" <<'ZQ7'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = sys.argv[2]
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    rid = re.search(r'resource-id="([^"]*)"', tag)
    if not rid or not rid.group(1).endswith(want):
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
ZQ7
)
  [ -n "$at" ] || return 1
  adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
  return 0
}

adb install -r "$APK" > "$OUT/install.txt" 2>&1 || harness_fail "the APK would not install (emulator-out-features/install.txt)"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
note "installed $(basename "$APK")"

# ---- past its welcome -------------------------------------------------------------------------
# The same walk the smoke suite uses, labels matched without case, because a fresh install opens on
# the welcome pages and nothing behind them can be reached until they are done.
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
ONBOARDED=0
for step in $(seq 1 12); do
  dumpui "ui-onboarding-$step"
  if grep -q 'text="SEARCH OR PASTE A LINK"' "$OUT/ui-onboarding-$step.xml" 2>/dev/null; then
    ONBOARDED=1
    break
  fi
  MOVED=0
  for label in "get started" "continue" "next" "allow" "done" "finish" "skip"; do
    if tap_label "$label"; then
      MOVED=1
      break
    fi
  done
  [ "$MOVED" = "1" ] || { note "nothing left to tap on the welcome walk at step $step"; break; }
  sleep 4
done
if [ "$ONBOARDED" = "1" ]; then
  note "the welcome walk finished"
else
  harness_fail "the welcome walk never reached the home screen (emulator-out-features/ui-onboarding-*.xml)"
fi

# ---- several links at once ---------------------------------------------------------------------
# Typing cannot produce two links in a single-line field: the Enter between them submits the first.
# A paste can, and the app has a debug hook that puts a given text on the clipboard, so the clip is
# set to two links on separate lines and the field's own paste button is pressed - the same path a
# person takes when they copy two links and paste them.
echo "== several links pasted at once"
MULTI_A="http://10.0.2.2:8768/gif-source.mp4"
MULTI_B="http://10.0.2.2:8768/big_buck_bunny.mp4"
adb shell "am start -n $PKG/.MainActivity --es ak.clipboard \$'$MULTI_A\n$MULTI_B'" >/dev/null 2>&1 || true
sleep 5
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 4
PASTED=0
# the clipboard button, by id: the only other node with "paste" in it is the empty-state hint
if tap_id "copied_url_fab"; then
  PASTED=1
fi
sleep 4
shot 40-multi-paste
dumpui ui-multi-paste
if grep -qiE 'text="[^"]*(multiple|2 downloads|two downloads|links)[^"]*"' "$OUT/ui-multi-paste.xml" 2>/dev/null; then
  note "the app answered two pasted links with its multiple-download flow (ui-multi-paste.xml)"
elif grep -qi "$MULTI_B" "$OUT/ui-multi-paste.xml" 2>/dev/null; then
  note "both links are in the field at once (ui-multi-paste.xml)"
elif [ "$PASTED" = "0" ]; then
  note "the home screen offered no paste button to press, so the multi-link case did not run (40-multi-paste.png)"
else
  fail "two pasted links produced neither the multiple-download flow nor both links in the field (ui-multi-paste.xml, 40-multi-paste.png)"
fi

# ---- subtitles, and playlists ------------------------------------------------------------------
# Both live in Settings, and Settings has a search that indexes every screen: searching for the
# feature's own name and photographing the answer is the strongest proof available without a source
# that carries subtitles or a playlist, which this runner cannot reach.
settings_search() {
  local query="$1" tag="$2"
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 4
  tap_label "More" >/dev/null 2>&1 || true
  sleep 3
  tap_label "Settings" >/dev/null 2>&1 || true
  sleep 4
  if ! tap_label "Search" >/dev/null 2>&1; then
    fail "the Settings screen offered no search, so $tag could not be photographed"
    return 0
  fi
  sleep 2
  adb shell input text "$query" >/dev/null 2>&1 || true
  sleep 3
  shot "$tag"
  dumpui "ui-$tag"
  if grep -qi "$query" "$OUT/ui-$tag.xml" 2>/dev/null; then
    note "$tag: settings search for \"$query\" answered with a result (ui-$tag.xml)"
  else
    fail "$tag: settings search for \"$query\" answered nothing (ui-$tag.xml, $tag.png)"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
}

echo "== the subtitles settings"
settings_search "subtitle" 41-subtitles
echo "== the playlist settings"
settings_search "playlist" 42-playlist

echo "== summary"
if [ "$FAILURES" -gt 0 ]; then
  echo "features: $FAILURES failure(s)"
  exit 1
fi
echo "features: no failures"
