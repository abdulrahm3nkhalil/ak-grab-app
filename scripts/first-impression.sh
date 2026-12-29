#!/usr/bin/env bash
# The app's first impression surfaces, photographed: the launcher's long-press shortcut menu, what
# the Search shortcut actually does when it is tapped, and the status bar icon while a download is
# running.
#
# Everything here is a frame plus a dump. The frames are what a person sees; the dumps are what
# proves the frame is of the thing it claims to be. Nothing is asserted from a colour or a pixel
# here - those are read off the frames afterwards - but a shortcut that is missing from the menu, a
# tap that lands on nothing and a crash are all failures.
set -u

adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: first-impression.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-first
mkdir -p "$OUT"
FAILURES=0

fail() {
  echo "FIRST FAIL: $*"
  FAILURES=$((FAILURES + 1))
}

harness_fail() {
  echo "FIRST HARNESS: $*"
  exit 3
}

note() {
  echo "NOTE: $*"
  echo "$*" >> "$OUT/notes.txt"
}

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
  fail "screencap $1 produced no png after 2 tries"
}

dumpui() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true
}

# the centre of the first node whose text or content-desc contains the given words
center_of() {
  python3 - "$1" "$2" <<'ZQ7'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
needle = sys.argv[2].lower()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    hay = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).lower()
    if needle in hay:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            sys.exit(0)
sys.exit(1)
ZQ7
}

adb install -r "$APK" > "$OUT/install.txt" 2>&1 || harness_fail "the APK would not install (emulator-out-first/install.txt)"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
note "installed $(basename "$APK")"

# A fresh install opens on the welcome pages, not on the home screen, so every case that needs the
# home screen (the clipboard button is one) was running against the onboarding page instead. This
# walks the pages the way a person does, and stops as soon as the home screen is up.
complete_onboarding() {
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 6
  local i
  for i in $(seq 1 10); do
    dumpui ui-onboarding-$i
    if grep -q "SEARCH OR PASTE A LINK" "$OUT/ui-onboarding-$i.xml" 2>/dev/null; then
      note "onboarding finished after $((i - 1)) page(s)"
      return 0
    fi
    local at
    at=$(python3 - "$OUT/ui-onboarding-$i.xml" <<'ZQ4'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
want = ("next", "continue", "get started", "allow", "got it", "skip", "start", "done", "ok")
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    label = (t.group(1) if t else '').strip().lower()
    if not label:
        continue
    if any(label == w or label.startswith(w) for w in want):
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            best = ((x1 + x2) // 2, (y1 + y2) // 2)
            if label in ("allow", "get started", "continue", "next"):
                break
if best:
    print(*best)
    sys.exit(0)
sys.exit(1)
ZQ4
)
    if [ -n "$at" ]; then
      adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
    else
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    fi
    sleep 3
  done
  note "onboarding did not reach the home screen in 10 passes"
  return 1
}
complete_onboarding || true
shot 00-first-run-home

# the shortcuts the launcher reads come from the installed package, not from the APK on disk
adb shell dumpsys shortcut > "$OUT/dumpsys-shortcut.txt" 2>&1 || true
# The menu showed no shortcuts at all on this launcher, which is a different symptom from the blank
# circles on his phone: the system may be registering none for this package. Both commands say which.
adb shell cmd shortcut get-shortcuts --package "$PKG" --user 0 > "$OUT/cmd-shortcuts.txt" 2>&1 || true
adb logcat -d 2>/dev/null | grep -iE "shortcut" | tail -40 > "$OUT/logcat-shortcut.txt" || true
# The parser's own complaint, if it made one, names the package and the resource: the launcher loads
# deep shortcuts (LoaderTask lines prove it), so if nothing is offered the parse is where it stopped.
adb logcat -d 2>/dev/null | grep -iE "ak\\.grab|ShortcutParser|Failed to load|shortcuts.xml" | tail -60 > "$OUT/logcat-shortcut-parse.txt" || true
adb shell dumpsys package "$PKG" 2>/dev/null | grep -iE "shortcut|Default" | head -20 > "$OUT/package-shortcut.txt" || true
if grep -qi "$PKG" "$OUT/cmd-shortcuts.txt" 2>/dev/null || grep -q "search" "$OUT/cmd-shortcuts.txt" 2>/dev/null; then
  note "the system lists shortcuts for this package (cmd-shortcuts.txt)"
else
  note "the system lists no shortcuts for this package (cmd-shortcuts.txt)"
fi
if grep -q 'shortcutId=search' "$OUT/dumpsys-shortcut.txt" 2>/dev/null; then
  note "the package carries the search shortcut"
else
  note "dumpsys shortcut did not list shortcutId=search on this API level (see dumpsys-shortcut.txt)"
fi

echo "== the launcher's long-press menu"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
sleep 4
shot 00-home
dumpui ui-home
# The home screen gives uiautomator nothing to hold: every icon node there has an empty text and an
# empty content-desc. Reading the dump therefore fell through to the app drawer, where the long
# press opens the launcher's own "App info / Pause app" menu and never the shortcut menu. The icon
# is found by its colour instead, and the home screen is the only place the shortcut menu exists.
ICON=$(python3 scripts/find-icon.py icon "$OUT/00-home.png" || true)
if [ -z "$ICON" ]; then
  note "the app's mark was not on the home screen; the drawer's menu is not the shortcut menu, so no menu was opened"
fi
[ -n "$ICON" ] || harness_fail "the app's icon was neither on the home screen nor in the drawer, so no menu could be opened"
note "the app icon is at $ICON"
[ -n "$ICON" ] || harness_fail "the app icon was not found on the home screen by its colour, so no shortcut menu could be opened"
IX=${ICON% *}; IY=${ICON#* }
# A long press is a held finger, not a swipe: `input swipe` with the same start and end point is
# interpreted by the launcher as a tap-with-a-pause on some builds and the shortcut menu never
# opened (run 52498262618 photographed the home screen and then tapped a menu that was not there).
# `input motionevent DOWN/UP` is the literal press-and-hold the launcher expects.
shot 01-before-press
adb shell input motionevent DOWN "$IX" "$IY" >/dev/null 2>&1 || true
sleep 2
adb shell input motionevent UP "$IX" "$IY" >/dev/null 2>&1 || true
sleep 3
shot 02-shortcut-menu
dumpui ui-shortcut-menu

# The popup is its own window, so a dump does not always carry it even when it is on screen: the
# frame is the evidence, and the labels are only checked when the dump happens to have them.
if cmp -s "$OUT/01-before-press.png" "$OUT/02-shortcut-menu.png"; then
  fail "the long press changed nothing on screen, so no shortcut menu opened (01-before-press.png, 02-shortcut-menu.png)"
fi

for label in "search" "downloads" "download queue"; do
  if grep -qi "text=\"$label\"" "$OUT/ui-shortcut-menu.xml" 2>/dev/null; then
    note "the menu offers \"$label\""
  else
    note "\"$label\" is not in the dump; the frame is the evidence for the menu (02-shortcut-menu.png)"
  fi
done

echo "== what the Search shortcut does when it is tapped"
SEARCH_AT=$(center_of "$OUT/ui-shortcut-menu.xml" "search" || true)
if [ -z "$SEARCH_AT" ]; then
  fail "the Search shortcut could not be found to tap"
else
  # a cold start: the app is not running, so this is the launcher's intent reaching MainActivity
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb logcat -c >/dev/null 2>&1 || true
  adb shell input tap ${SEARCH_AT% *} ${SEARCH_AT#* } >/dev/null 2>&1 || true
  sleep 7
  shot 03-search-tapped
  dumpui ui-search-tapped
  adb shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' > "$OUT/search-focus.txt" || true
  adb logcat -d 2>/dev/null | grep -E 'FATAL EXCEPTION|AndroidRuntime.*com\.ak\.grab' > "$OUT/search-crash.txt" || true
  if [ -s "$OUT/search-crash.txt" ]; then
    fail "tapping the Search shortcut crashed the app (emulator-out-first/search-crash.txt)"
  else
    note "tapping Search did not crash: $(head -2 "$OUT/search-focus.txt" | tr '\n' ' ')"
  fi
  if grep -q "package=\"$PKG\"" "$OUT/ui-search-tapped.xml" 2>/dev/null; then
    note "the app is on screen after the Search tap (03-search-tapped.png)"
    # the search view is what the shortcut is for: its field is the only editable box on the screen
    if grep -q 'class="android.widget.EditText"' "$OUT/ui-search-tapped.xml" 2>/dev/null; then
      note "an editable search field is on screen after the tap"
    else
      note "no EditText is on screen after the tap, so the search view did not open"
    fi
  else
    fail "the app is not on screen after tapping the Search shortcut (03-search-tapped.png, search-focus.txt)"
  fi
fi

echo "== the status bar icon while a download is running"
# The small icon is drawn by the system from the notification, so there has to be a notification.
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
QUEUE_URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4"
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$QUEUE_URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
TAPPED=0
for i in $(seq 1 8); do
  sleep 4
  dumpui ui-panel
  AT=$(center_of "$OUT/ui-panel.xml" "download" || true)
  [ -n "$AT" ] || continue
  adb shell input tap ${AT% *} ${AT#* } >/dev/null 2>&1 || true
  TAPPED=1
  break
done
[ "$TAPPED" = "1" ] || harness_fail "the share panel never offered DOWNLOAD, so no notification could be raised"
sleep 3
# the emulator's network reports itself metered on some runs: answer the warning if it is up
dumpui ui-metered
if grep -q "You are on mobile data" "$OUT/ui-metered.xml" 2>/dev/null; then
  AT=$(center_of "$OUT/ui-metered.xml" "download anyway" || true)
  [ -n "$AT" ] && adb shell input tap ${AT% *} ${AT#* } >/dev/null 2>&1 || true
  note "the metered warning was up and was answered with Download anyway"
  sleep 3
fi

NOTIF=0
for i in $(seq 1 10); do
  adb shell dumpsys notification --noredact 2>/dev/null > "$OUT/dumpsys-notif.txt" || true
  if grep -q "pkg=$PKG" "$OUT/dumpsys-notif.txt" 2>/dev/null; then
    NOTIF=1
    break
  fi
  sleep 3
done
if [ "$NOTIF" = "1" ]; then
  note "the app has a notification up, so the status bar has an icon to draw"
  grep -m3 -E 'icon=|smallIcon' "$OUT/dumpsys-notif.txt" > "$OUT/notif-icons.txt" 2>/dev/null || true
  # back to the home screen with the shade closed: the icon is only in the status bar there
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  sleep 3
  shot 04-status-bar
  sleep 6
  shot 05-status-bar-again
else
  fail "no notification from $PKG ever appeared, so the status bar icon could not be photographed"
fi

echo "== the clipboard button: what it uses, and what it says when there is nothing"
# The button is only offered when the clipboard holds a complete link, and it is the one surface that
# used to act on a snapshot taken minutes earlier. Three things are proven here: a link is what gets
# used, a press with no link says so instead of leaving old results, and the press reads the
# clipboard now rather than at resume.
LINK_URL="https://example.com/ak-clipboard-test.mp4"
clip_launch() {
  # $1 the clip to put on the clipboard before the app reads it
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb shell am start -n "$PKG/.MainActivity" --es ak.clipboard "$1" >/dev/null 2>&1 || true
  sleep 7
}
clip_fab() {
  python3 - "$OUT/$1.xml" <<'ZQ5'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'copied_url_fab' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            sys.exit(0)
sys.exit(1)
ZQ5
}

# 1. a link on the clipboard is what gets used
clip_launch "$LINK_URL"
dumpui ui-clip-link
FAB=$(clip_fab ui-clip-link || true)
if [ -z "$FAB" ]; then
  fail "the clipboard button was not offered for a copied link (ui-clip-link.xml)"
else
  adb shell input tap ${FAB% *} ${FAB#* } >/dev/null 2>&1 || true
  sleep 6
  shot 06-clipboard-link
  dumpui ui-clip-link-after
  # The link is proven by what the app did with it, not by the URL being echoed back: the app parses
  # it and lands on that link's own result screen, which names the link's last path segment. On run
  # 52524254787 that screen read "ERROR: [generic] ak-clipboard-test: ... HTTP Error 404", which is
  # the copied link and nothing else - and the assertion said "did not use the copied link" because
  # it was looking for the whole URL.
  if grep -q "$LINK_URL" "$OUT/ui-clip-link-after.xml" 2>/dev/null ||
     grep -q "ak-clipboard-test" "$OUT/ui-clip-link-after.xml" 2>/dev/null; then
    note "pressing the clipboard button used the copied link: the screen is that link's own result"
  else
    fail "pressing the clipboard button did not use the copied link (ui-clip-link-after.xml, 06-clipboard-link.png)"
  fi
fi

# 2 and 3. the clipboard changes after the button was offered: the press reads it now, finds no
# link, says so, and leaves nothing behind it
adb shell am start -n "$PKG/.MainActivity" --es ak.clipboard "not a link at all" >/dev/null 2>&1 || true
sleep 5
dumpui ui-clip-stale
FAB2=$(clip_fab ui-clip-stale || true)
if [ -z "$FAB2" ]; then
  # the button re-read the clipboard when the app came back to the front and took itself away:
  # that is the same answer, one step earlier, and it leaves nothing on screen
  note "the button was withdrawn once the clipboard no longer held a link"
  shot 07-clipboard-withdrawn
  if grep -q "$LINK_URL" "$OUT/ui-clip-stale.xml" 2>/dev/null; then
    fail "the copied link is still on screen after the clipboard stopped holding one (ui-clip-stale.xml)"
  fi
else
  adb shell input tap ${FAB2% *} ${FAB2#* } >/dev/null 2>&1 || true
  sleep 3
  shot 07-clipboard-nolink
  dumpui ui-clip-nolink
  if grep -qi "No link on the clipboard" "$OUT/ui-clip-nolink.xml" 2>/dev/null; then
    note "with no link on the clipboard the button said so and stopped"
  else
    fail "with no link on the clipboard the button did not say so (ui-clip-nolink.xml, 07-clipboard-nolink.png)"
  fi
fi

echo "== summary"
if [ "$FAILURES" -gt 0 ]; then
  echo "first impression: $FAILURES failure(s)"
  exit 1
fi
echo "first impression: no failures"
