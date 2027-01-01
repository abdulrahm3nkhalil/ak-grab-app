#!/usr/bin/env bash
# The notification card's frames, and nothing else.
#
# The card is the one picture that keeps being owed, and it kept being lost behind a full smoke suite
# that fails somewhere else first - the onboarding walk, the release build, a MediaStore row, the
# queue section. This job has one purpose: install the build, raise the finished card through the
# debug hook, photograph it at default and at 200 percent, press both of its actions, and photograph
# what each one opened. No download, no fixture, no unrelated assertions.
set -u

adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: card-frames.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-card
mkdir -p "$OUT"
FAILURES=0

fail() { echo "CARD FAIL: $*"; FAILURES=$((FAILURES + 1)); }
harness_fail() { echo "CARD HARNESS: $*"; exit 3; }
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

# the centre of the first node whose text is exactly the given label
center_of_text() {
  python3 - "$1" "$2" <<'ZQ3'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
want = sys.argv[2]
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if t and t.group(1).strip() == want:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            sys.exit(0)
sys.exit(1)
ZQ3
}

adb install -r "$APK" > "$OUT/install.txt" 2>&1 || harness_fail "the APK would not install (emulator-out-card/install.txt)"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
note "installed $(basename "$APK")"

# the card is built by the app, so the app has to be running to build it
raise_card() {
  local scale="$1"
  adb shell settings put system font_scale "$scale" >/dev/null 2>&1 || true
  # A force-stop leaves the app's notifications in the shade, so the previous pass's empty summary
  # was still there to be photographed and read as this pass's card. Clear the app's data so the
  # shade starts empty and anything in it was posted by this launch.
  adb shell pm clear "$PKG" >/dev/null 2>&1 || true
  adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
  adb logcat -c >/dev/null 2>&1 || true
  adb shell am start -n "$PKG/.MainActivity" --es ak.notif-card "This_is_a_long_video_title_that_will_not_fit_on_one_line_in_the_card_1080p" >/dev/null 2>&1 || true
  sleep 8
  adb shell dumpsys notification --noredact 2>/dev/null > "$OUT/dumpsys-$scale.txt" || true
  adb logcat -d 2>/dev/null | grep -iE "AKHOOK|NotificationService|NotificationManager|ak\.grab" | tail -120 > "$OUT/logcat-$scale.txt" || true
  # The app is in the foreground after the launch, and on a fresh install that is its welcome page:
  # the shade does not come down over it, which is why the 200 percent frame was the welcome screen.
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  sleep 3
  # The empty worker summary also carries pkg=com.ak.grab, so matching on the package called a shade
  # with no card a success for three runs. The finished card is the record on channel 3b.
  if grep -q "channel=3b" "$OUT/dumpsys-$scale.txt" 2>/dev/null; then
    note "the finished card is in the shade at font scale $scale"
    return 0
  fi
  if grep -q "pkg=$PKG" "$OUT/dumpsys-$scale.txt" 2>/dev/null; then
    note "only the empty summary is in the shade at font scale $scale, no card on channel 3b"
  else
    note "nothing from the app is in the shade at font scale $scale"
  fi
  return 1
}

photograph() {
  local tag="$1"
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  sleep 2
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 5
  shot "card-$tag-collapsed"
  dumpui "ui-card-$tag-collapsed"

  # The card draws itself in full inside the row, so there is usually nothing to expand. Trying the
  # gesture anyway sometimes pulled the panel to its quick settings page and threw away a frame that
  # was already right, so the gesture only happens when the action row is not on screen yet.
  if grep -q 'text="Open file"' "$OUT/ui-card-$tag-collapsed.xml" 2>/dev/null; then
    note "the card is drawn in full at $tag with its action row, nothing to expand"
    cp "$OUT/card-$tag-collapsed.png" "$OUT/card-$tag-expanded.png"
    dumpui "ui-card-$tag-expanded"
    return 0
  fi
  # Opening the row takes a gesture, and every attempt so far failed for its own reason: a tap on the
  # chevron (which is at 862,775 here, not where I aimed) closed the shade; a 400 ms swipe was read as
  # a fling; a 1200 ms swipe from a fixed 42 percent of the screen pulled the panel to the quick
  # settings page, because at 200 percent the row sits lower and the drag started in the gap above it.
  # So take the row's position from the dump, keep the drag short, and say which way it went wrong.
  local size w h x y0 y1 at
  size=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  w=${size%x*}; h=${size#*x}
  x=$(( w / 2 ))
  at=$(center_of_text "$OUT/ui-card-$tag-collapsed.xml" "AK Grab" || true)
  if [ -n "$at" ]; then
    y0=${at#* }
    note "the row's own name is at $at, so the drag starts there"
  else
    y0=$(( h * 42 / 100 ))
    note "the dump carried no AK Grab row, so the drag falls back to 42 percent of the screen"
  fi
  y1=$(( y0 + h * 12 / 100 ))

  adb shell input swipe $x $y0 $x $y1 600 >/dev/null 2>&1 || true
  sleep 3
  shot "card-$tag-expanded"
  if cmp -s "$OUT/card-$tag-collapsed.png" "$OUT/card-$tag-expanded.png"; then
    adb shell "input motionevent DOWN $x $y0; i=1; while [ \$i -le 8 ]; do input motionevent MOVE $x \$(( $y0 + $h * 12 * i / 800 )); i=\$(( i + 1 )); done; input motionevent UP $x $y1" >/dev/null 2>&1 || true
    sleep 3
    shot "card-$tag-expanded"
  fi
  dumpui "ui-card-$tag-expanded"
  # The card draws itself in full in the row, so there is often nothing to expand and the drag
  # correctly changes nothing. What matters is that the card is on screen with its action row, so
  # judge that, and treat a drag that moved nothing as fine when the row is already complete.
  if grep -q 'text="Open file"' "$OUT/ui-card-$tag-expanded.xml" 2>/dev/null; then
    note "the card is drawn in full at $tag with its action row, nothing left to expand"
  elif cmp -s "$OUT/card-$tag-collapsed.png" "$OUT/card-$tag-expanded.png"; then
    fail "the frame did not move at $tag and the card's action row is not on screen"
  elif ! grep -q 'text="AK Grab"' "$OUT/ui-card-$tag-expanded.xml" 2>/dev/null; then
    fail "the drag left the notification list at $tag, so card-$tag-expanded is not the card (no AK Grab row in ui-card-$tag-expanded.xml)"
  fi
}

press_action() {
  local tag="$1" label="$2"
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 3
  dumpui "ui-actions-$tag"
  local at
  at=$(center_of_text "$OUT/ui-actions-$tag.xml" "$label" || true)
  if [ -z "$at" ]; then
    # a shade dump does not always carry a RemoteViews row: the card's own fill is the map, and the
    # two halves are at a quarter and three quarters of its width
    shot "actions-frame-$tag"
    POINTS=$(python3 scripts/find-icon.py actions "$OUT/actions-frame-$tag.png" || true)
    if [ -n "$POINTS" ]; then
      set -- $POINTS
      if [ "$label" = "Share" ]; then at="$3 $4"; else at="$1 $2"; fi
      note "the dump did not carry \"$label\", so the press came off the card's fill at $at"
    else
      fail "the card's \"$label\" is neither in the dump nor findable on the frame at $tag"
      return 0
    fi
  fi
  adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
  sleep 4
  shot "action-$tag-$label"
  adb shell dumpsys window windows 2>/dev/null > "$OUT/action-$tag-$label.txt" || true
  if grep -qiE 'ChooserActivity|ResolverActivity|com.android.intentresolver' "$OUT/action-$tag-$label.txt" 2>/dev/null; then
    note "\"$label\" at $tag opened a chooser"
  elif grep -qiE 'Video|Photos|Files|Gallery' "$OUT/action-$tag-$label.txt" 2>/dev/null; then
    note "\"$label\" at $tag opened a viewer"
  else
    fail "\"$label\" at $tag opened nothing (action-$tag-$label.png, action-$tag-$label.txt)"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
}

echo "== the card at default text"
if raise_card 1.0; then
  photograph default
else
  fail "the card never appeared at default text (dumpsys-1.0.txt)"
fi

# The row's taps have to work with the app's process dead, or the row is only decoration. This kills
# the app after its card is in the shade and presses the card's own Open file.
cold_action() {
  echo "== the action row with the app killed"
  # Not force-stop: force-stopping a package cancels its notifications, which is why this case found
  # an empty shade. am kill takes the process and leaves the notification where it is.
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  sleep 2
  adb shell am kill "$PKG" >/dev/null 2>&1 || true
  sleep 3
  if adb shell pidof "$PKG" 2>/dev/null | grep -q .; then
    adb shell am kill --user 0 "$PKG" >/dev/null 2>&1 || true
    sleep 2
  fi
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 5
  shot "cold-shade"
  dumpui "ui-cold-shade"
  local at
  at=$(center_of_text "$OUT/ui-cold-shade.xml" "Open file" || true)
  if [ -z "$at" ]; then
    POINTS=$(python3 scripts/find-icon.py actions "$OUT/cold-shade.png" || true)
    if [ -n "$POINTS" ]; then
      set -- $POINTS
      at="$1 $2"
      note "the cold dump did not carry Open file, so the press came off the card's fill at $at"
    fi
  fi
  if [ -z "$at" ]; then
    fail "the shade after killing the app carried no card to press (cold-shade.png)"
    return 0
  fi
  adb shell pidof "$PKG" > "$OUT/cold-pid-before.txt" 2>/dev/null || true
  if grep -q . "$OUT/cold-pid-before.txt" 2>/dev/null; then
    note "the app still has a process ($(cat "$OUT/cold-pid-before.txt")), so this press is not a cold-process proof"
  else
    note "the app has no process at all, so this press is a cold-process proof"
  fi
  adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
  sleep 5
  shot "cold-open"
  adb shell dumpsys window windows 2>/dev/null > "$OUT/cold-open.txt" || true
  if grep -qiE 'Video|Photos|Files|Gallery' "$OUT/cold-open.txt" 2>/dev/null; then
    note "with the app killed, the card's Open file still opened a viewer"
  else
    fail "with the app killed, the card's Open file opened nothing (cold-open.png, cold-open.txt)"
  fi
}

echo "== the card at 200 percent"
if raise_card 2.0; then
  photograph 200
  press_action 200 "Open file"
  press_action 200 "Share"
  cold_action
else
  fail "the card never appeared at 200 percent (dumpsys-2.0.txt)"
fi
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true

echo "== summary"
if [ "$FAILURES" -gt 0 ]; then
  echo "card frames: $FAILURES failure(s)"
  exit 1
fi
echo "card frames: no failures"
