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
  # The app publishes videos into the video collection, not the downloads one: asking only
  # content://media/external/downloads answered "No result found." on 02f2931 for two files that
  # had just been written, which read as an app that dropped them.
  adb shell content query --uri content://media/external/video/media \
    --projection _display_name:relative_path:date_added 2>/dev/null | tr -d '\r' | tail -5
  adb shell content query --uri content://media/external/downloads \
    --projection _display_name:relative_path:date_added 2>/dev/null | tr -d '\r' | tail -3
}

# What is actually on the disk. A file the app writes itself is not necessarily in the MediaStore
# collection this query reads, so both are asked.
files_row() {
  # everything under Movies, whichever folder the app chose, then the two older guesses
  adb shell find /sdcard/Movies -type f 2>/dev/null | tr -d '\r' | tail -15
  adb shell ls -la /sdcard/Download 2>/dev/null | tr -d '\r' | tail -10
  adb shell find /sdcard -iname "*akgrab*" 2>/dev/null | tr -d '\r' | tail -10
}

# The AVD boots at 320x640; the sheet's controls are laid out for a phone, so the screen is set
# before anything draws, the same way the other emulator jobs do it.
WM=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
if [ "${WM%x*}" -lt 1000 ]; then
  echo "== setting a phone-sized screen (was $WM)"
  adb shell wm size 1080x2340 >/dev/null 2>&1 || true
  adb shell wm density 420 >/dev/null 2>&1 || true
  sleep 3
fi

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
  for i in 1 2 3 4 5 6 7 8 9 10; do
    adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -q "com.ak.grab/.receiver.ShareActivity" && break
    sleep 2
  done
  sleep 8
  if ! adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -q "com.ak.grab/.receiver.ShareActivity"; then
    note "the share panel did not come to the foreground; sending the intent once more"
    adb shell am start -a android.intent.action.SEND -t text/plain \
      --es android.intent.extra.TEXT "$URL" -n "$PKG/.receiver.ShareActivity" >> "$OUT/share-intent.txt" 2>&1
    sleep 8
  fi
}

# The run's own log is kept whatever happens to the script: it is where the sheet's state and the
# engine's start are written, and a run that stops early is exactly the one worth reading.
trap 'adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true' EXIT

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

# What the sheet actually holds, read from its own dump: this is not the design's list of
# entries, and saying so is more useful than tapping at names that are not there.
for ID in title_textinput outputPath bottom_sheet_ok; do
  if grep -q "com.ak.grab:id/$ID" "$OUT/ui-more-options.xml" 2>/dev/null; then
    note "control present: $ID"
  else
    note "control missing: $ID"
  fi
done
for ENTRY in Subtitles Cut "File name" Folder SponsorBlock; do
  note "no '$ENTRY' control on this sheet as it stands"
done

# The centre of the EditText that lives inside the layout with the given id, read from a fresh
# dump every time it is asked for. The keyboard moves the sheet, so coordinates from before it
# appeared are stale by the time they are used.
# Is the EditText inside this row focused? The title field never took a tap on 05e5a61 - the dump
# showed focused="false" with the hint still in place - so focus is asked for and proved before
# anything is typed, and TAB moves focus into the field when the tap does not.
edit_focused() {
  local id="$1"
  python3 - "$OUT/ui.xml" "$id" <<'ZP4M'
import re, sys
xml, wanted = sys.argv[1], sys.argv[2]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
box = None
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'resource-id="com.ak.grab:id/%s"' % wanted in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            box = tuple(int(x) for x in b.groups())
        break
if box is None:
    sys.exit(1)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'android.widget.EditText' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x0, y0, x1, y1 = (int(x) for x in b.groups())
    if x0 >= box[0] - 4 and y0 >= box[1] - 4 and x1 <= box[2] + 4 and y1 <= box[3] + 4:
        sys.exit(0 if 'focused="true"' in tag else 1)
sys.exit(1)
ZP4M
}

field_center() {
  local id="$1"
  dump ui
  python3 - "$OUT/ui.xml" "$id" <<'ZP4M'
import re, sys
xml, wanted = sys.argv[1], sys.argv[2]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
box = None
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'resource-id="com.ak.grab:id/%s"' % wanted in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            box = tuple(int(x) for x in b.groups())
        break
if box is None:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'android.widget.EditText' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x0, y0, x1, y1 = (int(x) for x in b.groups())
    if x0 >= box[0] - 4 and y0 >= box[1] - 4 and x1 <= box[2] + 4 and y1 <= box[3] + 4:
        print((x0 + x1) // 2, (y0 + y1) // 2)
        break
ZP4M
}

# What the field holds, read from a fresh dump. Prints nothing when the field is not on screen.
field_text() {
  local id="$1"
  python3 - "$OUT/ui.xml" "$id" <<'ZP4M'
import re, sys
xml, wanted = sys.argv[1], sys.argv[2]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
box = None
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'resource-id="com.ak.grab:id/%s"' % wanted in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            box = tuple(int(x) for x in b.groups())
        break
if box is None:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'android.widget.EditText' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x0, y0, x1, y1 = (int(x) for x in b.groups())
    if x0 >= box[0] - 4 and y0 >= box[1] - 4 and x1 <= box[2] + 4 and y1 <= box[3] + 4:
        m = re.search(r'text="([^"]*)"', tag)
        print(m.group(1) if m else '')
        break
ZP4M
}

# Taps the field, clears it, types into it, and reads it back. The coordinates are taken again
# after the keyboard is up: the window gives up the keyboard's space now, so the sheet has moved
# by the time anything is typed, and the tap that used to be taken from the old dump landed on
# whatever had slid into that spot.
set_field() {
  local id="$1" value="$2"
  local attempt bounds got
  for attempt in 1 2 3; do
    bounds=$(field_center "$id")
    if [ -z "$bounds" ]; then
      note "field $id is not in the dump on attempt $attempt"
      sleep 2
      continue
    fi
    # the tap follows the dump with no sleep in between: the sheet rebuilds itself when the
    # formats arrive, and a position read before that rebuild is a position on the old layout.
    # That is how a tap meant for Title landed on the folder row and opened its dialog.
    adb shell input tap $bounds >/dev/null 2>&1
    sleep 2
    dump ui
    if grep -q "alertTitle" "$OUT/ui.xml" 2>/dev/null; then
      note "a dialog opened instead of the field; closing it and reading the position again"
      adb shell input keyevent 4 >/dev/null 2>&1
      sleep 2
      continue
    fi
    adb shell input keyevent 123 >/dev/null 2>&1
    for i in $(seq 1 60); do adb shell input keyevent 67 >/dev/null 2>&1; done
    sleep 1
    adb shell input text "$value" >/dev/null 2>&1
    sleep 2
    dump ui
    got=$(field_text "$id")
    note "field $id now reads: ${got:-<not in the dump>}"
    if [ "$got" = "$value" ]; then
      return 0
    fi
  done
  return 2
}

# Opens the panel and the More options sheet, and only returns 0 when the sheet's own controls
# are in the dump, so a case never runs against a screen that is not there.
open_more_options() {
  open_panel
  tap_text "More options" >/dev/null 2>&1
  for i in 1 2 3 4 5 6; do
    sleep 3
    dump ui-more-options-wait
    if grep -q "com.ak.grab:id/title_textinput" "$OUT/ui-more-options-wait.xml" 2>/dev/null; then
      # the sheet rebuilds itself when the formats arrive, which moves every row under it; the
      # fields are only worth touching once that has settled
      sleep 8
      return 0
    fi
    tap_text "More options" >/dev/null 2>&1
  done
  return 1
}

# Case 1: a typed Title must reach MediaStore as typed.
note "== case: typed title reaches the file name"
open_more_options || fail "case title: could not open More options"
TITLE_BOUNDS=$(field_center title_textinput)
if [ -n "$TITLE_BOUNDS" ]; then
  adb shell input tap $TITLE_BOUNDS >/dev/null 2>&1
  sleep 2
  adb shell input keyevent 123 >/dev/null 2>&1
  for i in $(seq 1 40); do adb shell input keyevent 67 >/dev/null 2>&1; done
  # Whether the typing landed at all is asked first, in the view tree: on cc5f430 this case failed
  # with "no MediaStore row carries the typed name" and there was no way to tell a name the app
  # dropped from a keystroke the emulator never delivered. The dump carries the field's own text
  # even where the keyboard covers it on screen. On 02f2931 the first attempt never landed, so the
  # tap and the typing are tried again before this case is allowed to say anything about the app.
  for TYPED in 1 2 3; do
    # focus first, and prove it in the view tree before a single key is sent
    TITLE_BOUNDS=$(field_center title_textinput)
    [ -n "$TITLE_BOUNDS" ] && adb shell input tap $TITLE_BOUNDS >/dev/null 2>&1
    sleep 1
    if ! edit_focused title_textinput; then
      for TAB in 1 2 3 4; do
        adb shell input keyevent 61 >/dev/null 2>&1
        sleep 1
        dump ui
        edit_focused title_textinput && break
      done
    fi
    adb shell input keyevent 123 >/dev/null 2>&1
    for i in $(seq 1 40); do adb shell input keyevent 67 >/dev/null 2>&1; done
    adb shell input text "akgrab-title-test" >/dev/null 2>&1
    sleep 2
    dump ui-title-typed
    grep -q "akgrab-title-test" "$OUT/ui-title-typed.xml" 2>/dev/null && break
  done
  if grep -q "akgrab-title-test" "$OUT/ui-title-typed.xml" 2>/dev/null; then
    note "title: the typed text is in the field, read back before the download"
  else
    fail "title: the typed text never reached the field, so this case tested nothing about the app"
  fi
  # The proof of the name is still the file that lands in MediaStore carrying it. OK sits at the
  # top of the sheet, above the keyboard, so it can always be pressed.
  tap_text "OK" || fail "case title: could not press OK"
  sleep 3
  tap_text "DOWNLOAD" || fail "case title: could not press DOWNLOAD"
  sleep 3
  shot 03-after-download
  dump ui-after-download
  # The engine is a bundled python that has to start before anything is fetched, so the file does
  # not appear in the first half minute: the row is looked for every ten seconds for a minute and
  # a half rather than once.
  ROWS=""
  for WAIT in $(seq 1 9); do
    sleep 10
    ROWS=$(media_row)
    if echo "$ROWS" | grep -qi "akgrab.title.test"; then
      break
    fi
  done
  echo "$ROWS" >> "$NOTES"
  FILES=$(files_row)
  echo "$FILES" >> "$NOTES"
  if echo "$ROWS$FILES" | grep -qi "akgrab.title.test"; then
    note "title: PASS, the typed name reached the device"
  elif grep -q "akgrab-title-test" "$OUT/ui-title-typed.xml" 2>/dev/null; then
    fail "title: no MediaStore row carries the typed name"
  else
    # the name never reached the field, so the file cannot be expected to carry it: this case
    # already failed once, and a second failure here would blame the app for the emulator
    note "title: the file verdict is not asked, because the typed name never reached the field"
  fi
else
  fail "title: the title field is not in the dump, so nothing was tested"
fi

# Case 2: a typed folder must be the folder the file lands in. The folder is not typed on the
# sheet: tapping that row opens a dialog with its own text field, and the folder is chosen there.
note "== case: typed folder is honoured"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
open_more_options || fail "case folder: could not open More options"
FOLDER_ROW=$(field_center outputPath)
if [ -n "$FOLDER_ROW" ]; then
  adb shell input tap $FOLDER_ROW >/dev/null 2>&1
  sleep 3
  dump ui-folder-dialog
  if grep -q "alertTitle" "$OUT/ui-folder-dialog.xml" 2>/dev/null; then
    note "the folder row opened its dialog, as it should"
    DIALOG_FIELD=$(python3 - "$OUT/ui-folder-dialog.xml" <<'ZP4M'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'android.widget.EditText' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x0, y0, x1, y1 = (int(x) for x in b.groups())
        print((x0 + x1) // 2, (y0 + y1) // 2)
        break
ZP4M
)
    if [ -n "$DIALOG_FIELD" ]; then
      adb shell input tap $DIALOG_FIELD >/dev/null 2>&1
      sleep 2
      adb shell input keyevent 123 >/dev/null 2>&1
      for i in $(seq 1 60); do adb shell input keyevent 67 >/dev/null 2>&1; done
      adb shell input text "Movies/AKGrabFolderTest" >/dev/null 2>&1
      sleep 2
      dump ui-folder-typed
      if grep -q "AKGrabFolderTest" "$OUT/ui-folder-typed.xml" 2>/dev/null; then
        note "folder: the typed folder is in the dialog's field, read back before the download"
      else
        fail "folder: the typed folder never reached the dialog's field, so this case tested nothing about the app"
      fi
      tap_text "OK" >/dev/null 2>&1
      sleep 3
      tap_text "OK" || fail "case folder: could not press the sheet's OK"
      sleep 3
      tap_text "DOWNLOAD" || fail "case folder: could not press DOWNLOAD"
      ROWS=""
      for WAIT in $(seq 1 9); do
        sleep 10
        ROWS=$(media_row)
        if echo "$ROWS" | grep -q "AKGrabFolderTest"; then
          break
        fi
      done
      echo "$ROWS" >> "$NOTES"
      FILES=$(files_row)
      echo "$FILES" >> "$NOTES"
      if echo "$ROWS$FILES" | grep -q "AKGrabFolderTest"; then
        note "folder: PASS, the file landed in the typed folder"
      else
        fail "folder: no MediaStore row is in the typed folder"
      fi
    else
      fail "folder: the dialog has no text field, so nothing was tested"
    fi
  else
    fail "folder: the folder row did not open its dialog, so nothing was tested"
  fi
else
  fail "folder: the folder row is not in the dump, so nothing was tested"
fi


note "== what this run proves"
note "title and folder are tested against MediaStore. Subtitles and cut have no control on this sheet, so they are absent rather than passing. SponsorBlock needs a YouTube link."


echo "OPTIONS: $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
