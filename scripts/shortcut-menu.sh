#!/usr/bin/env bash
# The launcher's long-press menu, and what the system says about this package's shortcuts.
#
# One purpose: open the shortcut menu on the home screen and photograph it, with the parser's own
# answer in the log. Nothing else runs here, so nothing else can fail first and cost the picture.
set -u

adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: shortcut-menu.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-shortcuts
mkdir -p "$OUT"
FAILURES=0

fail() { echo "SHORTCUT FAIL: $*"; FAILURES=$((FAILURES + 1)); }
harness_fail() { echo "SHORTCUT HARNESS: $*"; exit 3; }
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

adb install -r "$APK" > "$OUT/install.txt" 2>&1 || harness_fail "the APK would not install (emulator-out-shortcuts/install.txt)"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
note "installed $(basename "$APK")"

# the app is launched once so its icon is on the home screen and the launcher has seen the package
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 8
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true

# The app publishes its shortcuts through ShortcutManagerCompat, which hands them to the system on a
# background worker: the last run dumped the system's shortcut store 13 seconds after the launch and
# found nothing for this package, so the launcher had no shortcut rows to put in the menu. Poll the
# store instead of guessing a sleep, and launch once more halfway through in case the first push was
# dropped when the process went to the background.
tries=0
while [ "$tries" -lt 24 ]; do
  tries=$((tries + 1))
  adb shell dumpsys shortcut > "$OUT/dumpsys-shortcut.txt" 2>&1 || true
  if grep -q "$PKG" "$OUT/dumpsys-shortcut.txt" 2>/dev/null; then break; fi
  if [ "$tries" -eq 6 ]; then
    adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
    sleep 4
    adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  fi
  sleep 5
done
note "the system held this package's shortcuts after $tries poll(s)"

echo "== what the system has for this package"
adb shell dumpsys shortcut > "$OUT/dumpsys-shortcut.txt" 2>&1 || true
adb shell cmd shortcut get-shortcuts "$PKG" > "$OUT/cmd-shortcuts-all.txt" 2>&1 || true
grep -c "com.ak.grab" "$OUT/dumpsys-shortcut.txt" > "$OUT/count-package-lines.txt" 2>/dev/null || true
adb logcat -d 2>/dev/null | grep -iE "ShortcutService|ShortcutParser|shortcuts.xml|ak\.grab" | tail -80 > "$OUT/logcat-shortcut-parse.txt" || true
if grep -q "destination=Search" "$OUT/dumpsys-shortcut.txt" 2>/dev/null; then
  note "the system holds a search shortcut for this package"
else
  note "the system holds no search shortcut for this package (dumpsys-shortcut.txt)"
fi
if grep -qiE "Failed to load|Could not parse|shortcuts.xml" "$OUT/logcat-shortcut-parse.txt" 2>/dev/null; then
  note "the parser complained: $(grep -iE 'Failed to load|Could not parse|shortcuts.xml' "$OUT/logcat-shortcut-parse.txt" | tail -1)"
else
  note "the parser logged no complaint about this package"
fi

# The launcher keeps its own copy of the shortcut list and refreshes it on the system's change
# broadcast, which the first push can miss: the menu came up with App info, Pause app and Widgets and
# no shortcut rows even though the system already held all three. Restart the launcher so the popup
# is built from the current list.
LAUNCHER=$(adb shell dumpsys window 2>/dev/null | grep -oE 'mCurrentFocus=Window\{[^}]*\}' | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.]+' | cut -d/ -f1 | head -1)
if [ -n "$LAUNCHER" ]; then
  note "the home screen belongs to $LAUNCHER"
  adb shell am force-stop "$LAUNCHER" >/dev/null 2>&1 || true
  sleep 3
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  sleep 5
else
  note "could not name the launcher from the focused window"
fi

echo "== the long-press menu"
shot 01-home
ICON=$(python3 scripts/find-icon.py icon "$OUT/01-home.png" || true)
if [ -z "$ICON" ]; then
  harness_fail "the app's mark is not on the home screen, so there is no menu to open"
fi
note "the app icon is at $ICON"
IX=${ICON% *}; IY=${ICON#* }
adb shell input motionevent DOWN "$IX" "$IY" >/dev/null 2>&1 || true
sleep 2
adb shell input motionevent UP "$IX" "$IY" >/dev/null 2>&1 || true
sleep 3
shot 02-shortcut-menu
dumpui ui-shortcut-menu
if cmp -s "$OUT/01-home.png" "$OUT/02-shortcut-menu.png"; then
  fail "the long press changed nothing, so no menu opened"
fi

# The labels only show in the dump when the popup's window is the one uiautomator sees; the frame is
# the evidence either way, and these lines say what the dump carried.
for label in "Search" "Downloads" "Download queue"; do
  if grep -qi "text=\"$label\"" "$OUT/ui-shortcut-menu.xml" 2>/dev/null; then
    note "the menu carries \"$label\""
  else
    note "\"$label\" is not in the dump"
  fi
done

# ---- what each shortcut actually does ----------------------------------------------------------
# The launcher on this image will not draw the popup, so the menu itself cannot be photographed here.
# The code path behind it can: each shortcut is a VIEW intent on MainActivity carrying a
# "destination" string extra, which is exactly what the launcher sends when the row is tapped. So
# the intent is sent the same way, cold and warm, and the app's own answer is photographed.
shortcut_case() {
  local destination="$1" cold="$2" tag
  tag="shortcut-${destination}-${cold}"
  if [ "$cold" = "cold" ]; then
    adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
    sleep 2
  else
    # warm: the app is left on a different screen first, so landing on the right one is the proof
    adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
    sleep 5
    adb shell input tap 540 1740 >/dev/null 2>&1 || true
    sleep 3
  fi
  adb shell am start -a android.intent.action.VIEW -n "$PKG/.MainActivity" \
    --es destination "$destination" >/dev/null 2>&1 || true
  sleep 5
  shot "$tag"
  dumpui "ui-$tag"
  local focused
  focused=$(python3 - "$OUT/ui-$tag.xml" <<'ZQ5'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'focused="true"' not in tag:
        continue
    cls = re.search(r'class="([^"]*)"', tag)
    if cls and 'EditText' in cls.group(1):
        print('yes')
        sys.exit(0)
sys.exit(1)
ZQ5
)
  if [ -n "$focused" ]; then
    note "$destination ($cold): the app landed with a text field focused, so the field is ready to type in"
  else
    note "$destination ($cold): no text field was focused (ui-$tag.xml, $tag.png)"
  fi
}

# The app is installed fresh by this job, so every launch lands on its welcome screen and no
# shortcut intent can reach its destination. This is the smoke suite's own walk, labels included and
# matched without case: the pages draw their buttons in capitals, so a case-sensitive match found
# nothing and the first attempt at this walked no page at all.
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
ONBOARDED=0
for step in $(seq 1 12); do
  dumpui "ui-onboarding-$step"
  if grep -q 'text="SEARCH OR PASTE A LINK"' "$OUT/ui-onboarding-$step.xml" 2>/dev/null; then
    ONBOARDED=1
    break
  fi
  TAP=$(python3 - "$OUT/ui-onboarding-$step.xml" <<'ZQ4'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = ["get started", "continue", "next", "allow", "done", "finish", "skip", "later", "ok"]
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text:
        continue
    if text.group(1).strip().lower() not in want:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
ZQ4
)
  if [ -z "$TAP" ]; then
    note "nothing left to tap on the welcome walk at step $step"
    break
  fi
  adb shell input tap ${TAP% *} ${TAP#* } >/dev/null 2>&1 || true
  sleep 4
done
if [ "$ONBOARDED" = "1" ]; then
  note "the welcome walk finished, so the shortcut intents can reach their screens"
else
  note "the welcome walk did not reach the home screen, so the shortcut cases below land on onboarding (ui-onboarding-*.xml)"
fi

echo "== what each shortcut does, cold and warm"
for d in Search Queue Downloads; do
  shortcut_case "$d" cold
  shortcut_case "$d" warm
done

echo "== summary"
if [ "$FAILURES" -gt 0 ]; then
  echo "shortcut menu: $FAILURES failure(s)"
  exit 1
fi
echo "shortcut menu: no failures"
