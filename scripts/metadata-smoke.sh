#!/usr/bin/env bash
# AK Grab tags smoke: a tag typed into the Tags sheet really ends up inside the downloaded file, and
# a tag the person clears in that sheet is gone from the file it writes.
#
# This is not a screenshot pass. The file that lands on the device is pulled off it and read with
# ffprobe, so the claim "the tag is written into the file" is checked against the bytes rather than
# against the app's own opinion of what it did.
#
# The download is a plain audio file served from the runner over 10.0.2.2, because a YouTube link
# fails from a datacenter IP and the point here is the tag, not the extractor.
#
# Usage: scripts/metadata-smoke.sh   (run on an emulator with the debug APK installed)
set -uo pipefail

PKG=com.ak.grab
PORT=8766
OUT=emulator-out-metadata
URL="http://10.0.2.2:$PORT/tag-test.m4a"
ALBUM="Smoke Album"
TRACK="4"
YEAR="2026"
mkdir -p "$OUT"

adb() { command timeout 90 adb "$@"; }

# $1, when given, is the APK to install first (the emulator job passes the x86_64 debug split).
APK="${1:-}"

fail() {
  echo "FAIL: $*"
  echo "--- the dumps from this run are in $OUT"
  exit 1
}

note() { echo "   $*"; }

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
  echo "   screenshot $OUT/$1.png"
}

dump() {
  local name="$1"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-$name.xml" 2>/dev/null
  [ -s "$OUT/ui-$name.xml" ] || fail "uiautomator produced no dump ($name)"
}

# Tap a label in a dump that is already on disk, without taking a new one.
tap_text_in() {
  local file="$1" label="$2" bounds
  [ -s "$file" ] || return 1
  bounds=$(python3 - "$file" "$label" <<'ZS3'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
want = sys.argv[2].lower()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    value = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).lower()
    if want in value:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
ZS3
)
  [ -n "$bounds" ] || return 1
  adb shell input tap $bounds >/dev/null 2>&1
  return 0
}

# A swipe inside the largest scrollable view in a dump, from 80% of its height to 20% of it. Taken
# from the dump so it lands on the list rather than on a drag handle or a pinned button.
scroll_swipe() {
  python3 - "$1" <<'ZS4'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'scrollable="true"' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    area = (x2 - x1) * (y2 - y1)
    if best is None or area > best[0]:
        best = (area, x1, y1, x2, y2)
if best:
    _, x1, y1, x2, y2 = best
    h = y2 - y1
    print(f"{(x1 + x2) // 2} {y1 + int(h * 0.8)} {(x1 + x2) // 2} {y1 + int(h * 0.2)}")
ZS4
}

# A swipe inside the largest scrollable view in a dump, from 20% of its height to 80% of it: the
# way back to the top, where the sheet's header (and its Save button) sits.
scroll_back_swipe() {
  python3 - "$1" <<'ZS5'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'scrollable="true"' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    area = (x2 - x1) * (y2 - y1)
    if best is None or area > best[0]:
        best = (area, x1, y1, x2, y2)
if best:
    _, x1, y1, x2, y2 = best
    h = y2 - y1
    print(f"{(x1 + x2) // 2} {y1 + int(h * 0.2)} {(x1 + x2) // 2} {y1 + int(h * 0.8)}")
ZS5
}

# Save is an icon button in the sheet's header, and the header scrolls with the fields: typing the
# lower tags leaves it above the screen. This scrolls the sheet back to the top and taps it, and it
# fails loudly rather than pressing empty space. The run that only looked once for the label failed
# with "no Save button on the Tags sheet" while the dump showed the sheet scrolled to Track number.
tap_save() {
  local name="$1" i
  for i in $(seq 1 6); do
    dump "$name-$i"
    if tap_text_in "$OUT/ui-$name-$i.xml" "Save tags"; then return 0; fi
    SWIPE=$(scroll_back_swipe "$OUT/ui-$name-$i.xml")
    [ -n "$SWIPE" ] || SWIPE="160 110 160 330"
    adb shell input swipe $SWIPE 350 >/dev/null 2>&1
    sleep 1
  done
  return 1
}

# Tap the first node whose text or content-desc matches, by reading a dump. The bounds come from the
# dump rather than a guess, so a layout change cannot silently tap empty space.
tap_text() {
  local label="$1" name="$2" bounds x y
  dump "$name"
  bounds=$(python3 - "$OUT/ui-$name.xml" "$label" <<'PY'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
want = sys.argv[2].lower()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    value = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).lower()
    if want in value:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
  [ -n "$bounds" ] || return 1
  read -r x y <<< "$bounds"
  adb shell input tap "$x" "$y" >/dev/null 2>&1
  return 0
}

wait_for_file() {
  # $1 extension, $2 seconds. Audio lands in Music/AK Grab, video in Movies/AK Grab.
  # The full path is what comes back: `ls` over two folders prints bare names, and a bare name is
  # not something `adb pull` can fetch - the run that returned one found the file and then failed
  # with "could not pull tag-test.m4a off the device".
  local ext="$1" limit="${2:-300}" waited=0 found="" dir
  while [ "$waited" -lt "$limit" ]; do
    for dir in '/sdcard/Music/AK Grab' '/sdcard/Movies/AK Grab'; do
      found=$(adb shell "ls -t '$dir' 2>/dev/null" | tr -d '\r' | grep -i "\.$ext$" | head -1)
      if [ -n "$found" ]; then echo "$dir/$found"; return 0; fi
    done
    sleep 5
    waited=$((waited + 5))
  done
  return 1
}

if [ -n "$APK" ]; then
  echo "== install $APK"
  [ -f "$APK" ] || fail "the APK to install is not there: $APK"
  # the reason a failed install failed is the only useful thing in the line, so it is kept
  adb install -r -g "$APK" > "$OUT/install.txt" 2>&1 || { cat "$OUT/install.txt"; fail "could not install $APK (see install.txt)"; }
  adb shell dumpsys package "$PKG" 2>/dev/null | grep -E "versionName|firstInstallTime" | head -3 > "$OUT/package.txt" 2>&1 || true
  # The install answered "Success" and this check still failed 140ms later on run 52049299224: the
  # package manager had not listed it yet. It is asked again, a few times, before that is called a
  # failure - a check that races the thing it checks is a harness fault, not an app fault.
  # Every attempt says what it saw and when, because this check failed 20ms after a successful
  # install once and the log could not say whether the loop had run at all.
  adb wait-for-device >/dev/null 2>&1 || true
  INSTALLED=0
  for attempt in 1 2 3 4 5 6; do
    packages=$(adb shell pm list packages 2>&1 | tr -d '\r')
    count=$(printf '%s\n' "$packages" | grep -c . || true)
    echo "   attempt $attempt at $(date +%H:%M:%S): $count packages listed"
    if printf '%s\n' "$packages" | grep -qx "package:$PKG"; then
      INSTALLED=1
      echo "   the package manager lists the app (attempt $attempt)"
      break
    fi
    printf '%s\n' "$packages" | head -5
    sleep 3
  done
  if [ "$INSTALLED" != "1" ]; then
    cat "$OUT/install.txt" 2>/dev/null || true
    adb shell pm list packages | tr -d '\r' > "$OUT/package-list.txt" 2>&1 || true
    fail "the app is not installed after install (install.txt, package-list.txt)"
  fi
  note "installed"
fi

# The app opens on its welcome pages, and the search field only exists after them: the first run of
# this job photographed "WELCOME TO AK GRAB" and then failed looking for a field that was not there
# yet. The notification permission is granted rather than tapped, and the pages are walked.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 8
for i in $(seq 1 10); do
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-onboarding-$i.xml" 2>/dev/null
  TAPPED=0
  for label in "Get started" "GET STARTED" "Continue" "CONTINUE" "Next" "NEXT" "Done" "DONE" "Finish" "FINISH"; do
    BOUNDS=$(python3 - "$OUT/ui-onboarding-$i.xml" "$label" <<'ZQ7'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = sys.argv[2].lower()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip().lower() != want:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZQ7
)
    if [ -n "$BOUNDS" ]; then
      adb shell input tap $BOUNDS >/dev/null 2>&1
      echo "   onboarding: tapped $label"
      TAPPED=1
      sleep 4
      break
    fi
  done
  [ "$TAPPED" = "1" ] || break
done
sleep 3

echo "== a small audio file for the device to download"
# The file carries an album and an artist of its own: the second phase clears a tag and has to show
# that the file comes out with no album at all, the typed one and the site's own.
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=3" -c:a aac -b:a 64k \
  -metadata album="Original Album" -metadata artist="Original Artist" /tmp/tag-test.m4a \
  || fail "could not make the test file"
ls -l /tmp/tag-test.m4a
ffprobe -v error -show_entries format_tags -of json /tmp/tag-test.m4a
( cd /tmp && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SERVER=$!
trap 'kill "$SERVER" 2>/dev/null' EXIT
sleep 2
curl -sf "http://127.0.0.1:$PORT/tag-test.m4a" -o /tmp/served.m4a || fail "the test server is not answering"

echo "== clear the folders the download could land in"
adb shell "rm -rf '/sdcard/Music/AK Grab' '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true

echo "== paste the link on the home screen"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 8
shot 01-home
# the search field is the only EditText on the home screen
dump 01-home
FIELD=$(python3 - "$OUT/ui-01-home.xml" <<'PY'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'class="android.widget.EditText"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
[ -n "$FIELD" ] || fail "no search field on the home screen"
read -r FX FY <<< "$FIELD"
adb shell input tap "$FX" "$FY" >/dev/null 2>&1
sleep 1
adb shell input text "$URL" >/dev/null 2>&1
sleep 1
adb shell input keyevent 4 >/dev/null 2>&1 || true   # put the keyboard away
sleep 2
# ENTER in the field does nothing on this build: the home screen's DOWNLOAD button is what reads the
# link and answers with the card. The run before this one typed the link, sent ENTER, and then looked
# for a Tags chip on a card that had never been asked for.
dump 02-home-with-link
BOUNDS=$(python3 - "$OUT/ui-02-home-with-link.xml" <<'ZX2'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip().upper() != 'DOWNLOAD':
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZX2
)
if [ -n "$BOUNDS" ]; then
  adb shell input tap $BOUNDS >/dev/null 2>&1
  echo "   pressed the home screen's DOWNLOAD at $BOUNDS"
else
  note "no DOWNLOAD button in the dump after typing the link"
fi
CARD=""
for i in $(seq 1 12); do
  sleep 4
  dump "02-card-$i"
  if grep -qiE "AUTO|1080p|720p|video with audio|AUDIO ONLY" "$OUT/ui-02-card-$i.xml" 2>/dev/null; then
    CARD="$OUT/ui-02-card-$i.xml"
    break
  fi
done
shot 02-card
[ -n "$CARD" ] || fail "the card never showed a format list (dumps in $OUT)"

echo "== select the audio row, which is what this download is"
# The Tags chip is not on the card face. It lives in the adjust panel (adjust_audio.xml), which is
# included further down the same card and on this emulator's 320x640 screen sits below the fold. The
# runs before this one looked for the chip without ever scrolling to it, and one of them read a dump
# file the card loop never writes, so it fell back to tapping a group header.
ROW=$(python3 - "$CARD" <<'ZW7'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or 'audio only' not in t.group(1).lower():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZW7
)
[ -n "$ROW" ] || fail "the card has no 'audio only' row (dump: $CARD)"
adb shell input tap $ROW >/dev/null 2>&1
note "selected the audio row at $ROW"
sleep 3

echo "== More options is where the tags live"
# The Tags chip the old runs hunted for sits in the adjust panel, and the card this app shows keeps
# that panel off the face - so there was no way in at all. Tags is a row on More options now, which
# is where every other per-download value already lives.
if ! tap_text "More options" 03-more-options; then
  fail "the card has no More options row (dump: $CARD)"
fi
note "opened More options"
SHEET=""
for i in $(seq 1 8); do
  sleep 2
  dump "03-more-options-$i"
  if grep -qiE 'text="(Subtitles|SponsorBlock|Extra commands)"' "$OUT/ui-03-more-options-$i.xml" 2>/dev/null; then
    SHEET="$OUT/ui-03-more-options-$i.xml"
    break
  fi
done
shot 03-more-options
[ -n "$SHEET" ] || fail "More options never listed its rows (dumps in $OUT)"
grep -q 'text="Tags"' "$SHEET" || fail "More options has no Tags row (dump: $SHEET)"
if ! tap_text "Tags" "03-tags-tap"; then
  fail "could not tap the Tags row (dump: $SHEET)"
fi
note "opened the Tags sheet"
sleep 4
shot 04-tags-sheet
dump 04-tags-sheet
grep -q 'Album' "$OUT/ui-04-tags-sheet.xml" || fail "the Tags sheet has no Album field"
grep -q 'Genre' "$OUT/ui-04-tags-sheet.xml" || fail "the Tags sheet has no Genre field"
note "the sheet shows the audio tags"

echo "== type the tags"
# the fields are TextInputLayouts: tap the field by its hint text, then type into it
# The sheet's fields are longer than the screen: Year and everything after it are below the fold, so
# each label is looked for, the fields list scrolled when it is not there, and the label tapped once
# it is. The keyboard stays up between fields, so the scroll happens under it.
for pair in "Album:$ALBUM" "Track number:$TRACK" "Year:$YEAR"; do
  label="${pair%%:*}"; value="${pair#*:}"
  FOUND=0
  for i in $(seq 1 6); do
    dump "04-field-$i"
    if tap_text_in "$OUT/ui-04-field-$i.xml" "$label"; then FOUND=1; break; fi
    SWIPE=$(scroll_swipe "$OUT/ui-04-field-$i.xml")
    [ -n "$SWIPE" ] || SWIPE="160 330 160 110"
    adb shell input swipe $SWIPE 350 >/dev/null 2>&1
    sleep 1
  done
  [ "$FOUND" = "1" ] || fail "could not find the $label field to type into (dumps in $OUT)"
  sleep 1
  adb shell input text "$(echo "$value" | sed 's/ /%s/g')" >/dev/null 2>&1
  sleep 1
done
shot 05-tags-typed
tap_save 05-tags-typed || fail "no Save button on the Tags sheet"
sleep 3
shot 06-saved

echo "== download it"
# the Tags sheet closes back onto More options, whose button starts the download
if tap_text "Start download" 06-saved; then sleep 3; else
  tap_text "DOWNLOAD" 06-saved || fail "no button to start the download (dump: $OUT/ui-06-saved.xml)"
  sleep 3
fi
shot 07-downloading

FILE=$(wait_for_file m4a 420 || true)
if [ -z "$FILE" ]; then
  # A download that does not land has to say where it went: the app's own log, anything new on the
  # disk, and the state of its job. The run that only said "no file" left nothing to read.
  echo "== nothing landed; what the app logged"
  adb shell "logcat -d -v time" 2>/dev/null | grep -iE 'akgrab|akengine|ytdlp|workmanager|wm-|downloadworker|runtimemanager' > "$OUT/app-log.txt" 2>&1 || true
  tail -40 "$OUT/app-log.txt"
  echo "== what is new on the disk"
  adb shell "find /sdcard -newermt '-20 minutes' -type f" 2>/dev/null | head -40 > "$OUT/disk.txt" 2>&1 || true
  cat "$OUT/disk.txt"
  echo "== the app's job"
  adb shell "dumpsys jobscheduler" 2>/dev/null | grep -i -A6 'com.ak.grab' | head -40 > "$OUT/jobs.txt" 2>&1 || true
  head -20 "$OUT/jobs.txt"
  fail "no audio file landed in Music/AK Grab within seven minutes"
fi
note "landed: $FILE"

echo "== read the tags out of the file itself"
adb pull "$FILE" "$OUT/landed.m4a" >/dev/null 2>&1 || {
  adb shell "ls -l '/sdcard/Music/AK Grab'" > "$OUT/landed-listing.txt" 2>&1 || true
  cat "$OUT/landed-listing.txt"
  fail "could not pull $FILE off the device"
}
[ -s "$OUT/landed.m4a" ] || fail "the pulled file is empty"
ffprobe -v error -show_entries format_tags -of json "$OUT/landed.m4a" > "$OUT/landed-tags.json" 2>&1
cat "$OUT/landed-tags.json"

python3 - "$OUT/landed-tags.json" "$ALBUM" "$TRACK" "$YEAR" <<'PY' || fail "the tags in the file are not the tags that were typed"
import json, sys
tags = json.load(open(sys.argv[1])).get("format", {}).get("tags", {})
tags = {k.lower(): str(v) for k, v in tags.items()}
want = {"album": sys.argv[2], "track": sys.argv[3], "date": sys.argv[4]}
bad = {k: (v, tags.get(k)) for k, v in want.items() if tags.get(k) != v}
if bad:
    print("mismatched tags:", bad)
    sys.exit(1)
print("album, track and year are in the file exactly as typed")
PY

echo "== PASS so far: a typed tag is written into the downloaded file"

echo "== a tag the person clears is gone from the file"
# The sheet promises that a field the person empties removes that tag. The proof has to start from a
# value the sheet opened with, so the album is typed and saved on this card, the sheet is opened
# again - with that album in the field - and then cleared. The file that lands must have no album at
# all: not the typed one and not the "Original Album" the served file carries.
adb shell "rm -rf '/sdcard/Music/AK Grab'" >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 8
shot 08-home
dump 08-home
FIELD=$(python3 - "$OUT/ui-08-home.xml" <<'PY'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'class="android.widget.EditText"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
[ -n "$FIELD" ] || fail "no search field on the home screen (clear phase)"
read -r FX FY <<< "$FIELD"
adb shell input tap "$FX" "$FY" >/dev/null 2>&1
sleep 1
adb shell input text "$URL" >/dev/null 2>&1
sleep 1
adb shell input keyevent 4 >/dev/null 2>&1 || true
sleep 2
dump 08-home-with-link
BOUNDS=$(python3 - "$OUT/ui-08-home-with-link.xml" <<'ZX9'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or t.group(1).strip().upper() != 'DOWNLOAD':
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZX9
)
[ -n "$BOUNDS" ] || fail "no DOWNLOAD button after typing the link (clear phase)"
adb shell input tap $BOUNDS >/dev/null 2>&1
CARD2=""
for i in $(seq 1 12); do
  sleep 4
  dump "08-card-$i"
  if grep -qiE "AUTO|1080p|720p|video with audio|AUDIO ONLY" "$OUT/ui-08-card-$i.xml" 2>/dev/null; then
    CARD2="$OUT/ui-08-card-$i.xml"
    break
  fi
done
[ -n "$CARD2" ] || fail "the card never showed a format list in the clear phase (dumps in $OUT)"
ROW2=$(python3 - "$CARD2" <<'ZW9'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t or 'audio only' not in t.group(1).lower():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
ZW9
)
[ -n "$ROW2" ] || fail "the card has no 'audio only' row in the clear phase"
adb shell input tap $ROW2 >/dev/null 2>&1
sleep 3

tap_text "More options" 08-more-options || fail "no More options row in the clear phase"
sleep 3
tap_text "Tags" 08-tags-tap || fail "could not tap the Tags row in the clear phase"
sleep 4
dump 08-tags-sheet
grep -q 'Album' "$OUT/ui-08-tags-sheet.xml" || fail "the clear phase sheet has no Album field"

# type the album and save it: the sheet now has a value of its own to open with next time
TYPED=0
for i in $(seq 1 6); do
  dump "08-field-$i"
  if tap_text_in "$OUT/ui-08-field-$i.xml" "Album"; then TYPED=1; break; fi
  SWIPE=$(scroll_swipe "$OUT/ui-08-field-$i.xml")
  [ -n "$SWIPE" ] || SWIPE="160 330 160 110"
  adb shell input swipe $SWIPE 350 >/dev/null 2>&1
  sleep 1
done
[ "$TYPED" = "1" ] || fail "could not find the Album field in the clear phase"
sleep 1
adb shell input text "$(echo "$ALBUM" | sed 's/ /%s/g')" >/dev/null 2>&1
sleep 1
tap_save 08-tags-saved || fail "no Save button on the clear phase sheet"
sleep 3

# open the sheet again: it must come back holding that album, which is the value about to be cleared
tap_text "More options" 08-more-options-again || fail "no More options row after saving"
sleep 3
tap_text "Tags" 08-tags-tap-again || fail "could not tap the Tags row again"
sleep 4
dump 08-tags-reopened
grep -q "$ALBUM" "$OUT/ui-08-tags-reopened.xml" \
  || fail "the sheet did not open with the album it had saved (dump: $OUT/ui-08-tags-reopened.xml)"
note "the sheet opened with the album in the field"

# clear it: put the cursor at the end of the field and delete every character
REACHED=0
for i in $(seq 1 6); do
  dump "08-clear-$i"
  if tap_text_in "$OUT/ui-08-clear-$i.xml" "$ALBUM"; then REACHED=1; break; fi
  SWIPE=$(scroll_swipe "$OUT/ui-08-clear-$i.xml")
  [ -n "$SWIPE" ] || SWIPE="160 330 160 110"
  adb shell input swipe $SWIPE 350 >/dev/null 2>&1
  sleep 1
done
[ "$REACHED" = "1" ] || fail "could not reach the album field to clear it"
sleep 1
adb shell input keyevent 123 >/dev/null 2>&1 || true
for i in $(seq 1 40); do adb shell input keyevent 67 >/dev/null 2>&1; done
sleep 2
shot 08-cleared
dump 08-cleared
if grep -q "$ALBUM" "$OUT/ui-08-cleared.xml"; then
  fail "the album field still holds its text after clearing (dump: $OUT/ui-08-cleared.xml)"
fi
note "the album field is empty"

tap_save 08-cleared-saved || fail "no Save button after clearing"
sleep 3
if tap_text "Start download" 08-cleared-saved; then sleep 3; else
  tap_text "DOWNLOAD" 08-cleared-saved || fail "no button to start the cleared download"
  sleep 3
fi
shot 09-cleared-download

FILE2=$(wait_for_file m4a 420 || true)
[ -n "$FILE2" ] || fail "the cleared download never landed in Music/AK Grab"
note "landed: $FILE2"
adb pull "$FILE2" "$OUT/cleared.m4a" >/dev/null 2>&1 || fail "could not pull $FILE2 off the device"
[ -s "$OUT/cleared.m4a" ] || fail "the pulled file is empty"
ffprobe -v error -show_entries format_tags -of json "$OUT/cleared.m4a" > "$OUT/cleared-tags.json" 2>&1
cat "$OUT/cleared-tags.json"

python3 - "$OUT/cleared-tags.json" <<'PY' || fail "the album the person cleared is still in the file"
import json, sys
tags = json.load(open(sys.argv[1])).get("format", {}).get("tags", {})
tags = {k.lower(): str(v) for k, v in tags.items()}
if "album" in tags:
    print("album is still in the file:", tags["album"])
    sys.exit(1)
print("no album in the file: the typed one was cleared and the site's own went with it")
PY

echo "== PASS: a typed tag is written into the file, and a tag the person clears is gone from it"
