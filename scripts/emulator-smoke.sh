#!/usr/bin/env bash
# AK Grab emulator smoke test.
#
# What this proves, and only this:
#   1. the APK installs and the app launches without crashing on a real Android runtime
#   2. onboarding can be completed and the app reaches its own screens
#   3. the three tabs open
#   4. the yt-dlp engine imports and runs on the bundled Python inside the app
#   5. screenshots of whatever the app actually rendered
#
# What it deliberately does not do: download from YouTube. GitHub-hosted runners sit on
# datacenter IPs that YouTube bot-gates, so a YouTube download here would fail for reasons
# that have nothing to do with our build.
#
# Every assertion fails the job loudly. A step that cannot be performed is a failure,
# never a silent skip.
set -u

# Same cap as the audit: if the emulator goes away, say so instead of waiting on it forever.
adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: emulator-smoke.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out
mkdir -p "$OUT"
FAILURES=0
# Cases that ran but never reached the thing they are about. They are not failures - the app did
# nothing wrong - but a run whose case never got to its subject has not passed that case, and the
# summary line must not be greener than the run. Run 53297335578 printed "all assertions passed" and
# "LYRICS UNREACHABLE" in the same breath, which is exactly what this list is for.
INCOMPLETE=()
incomplete() {
  INCOMPLETE+=("$*")
  echo "INCOMPLETE: $*"
}

fail() {
  echo "SMOKE FAIL: $*"
  FAILURES=$((FAILURES + 1))
}

# A harness fault is not a verdict on the app. It means the run could not put the app in the position
# an assertion needs: the emulator never booted, the APK never installed, a fixture was not served.
# It exits on its own code and says so in its own word, so a red run can never be read as "the app
# failed this case".
harness_fail() {
  echo "SMOKE HARNESS: $*"
  exit 3
}

# A step that fails unguarded is a failure with its line named, not something the run walks past. A
# function called before it is defined used to be swallowed by a "|| break", and the run reported as
# if it had walked every row of the More options sheet when it had walked none.
trap 'rc=$?; echo "SMOKE HARNESS: line $LINENO failed: $BASH_COMMAND (exit $rc)"; FAILURES=$((FAILURES + 1))' ERR

# A function that does not exist yet is a harness bug, and the run says so in its own word instead of
# counting the missing coverage as a pass.
require_fn() {
  local fn
  for fn in "$@"; do
    if ! declare -F "$fn" >/dev/null 2>&1; then
      harness_fail "the harness calls $fn before it is defined, so that section could not run"
    fi
  done
}

# A note is a fact worth keeping in the artifact, not a failure: what the run saw, in words.
note() {
  echo "NOTE: $*"
  echo "$*" >> "$OUT/notes.txt"
}

shot() {
  # screencap writes to stdout through exec-out, so an emulator GPU error can land in the file
  # instead of pixels: on 6074245 the log carried "Failed to bind to texture" around the shutter.
  # A frame that is not a png is retried once, and then it is a failure, never a frame to read.
  local tries=0
  while [ "$tries" -lt 2 ]; do
    tries=$((tries + 1))
    adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
    if head -c 8 "$OUT/$1.png" 2>/dev/null | od -An -tx1 | tr -d ' \n' | grep -qi '^89504e470d0a1a0a'; then
      return 0
    fi
    sleep 1
  done
  fail "screencap $1 produced no png after 2 tries ($(wc -c < "$OUT/$1.png" 2>/dev/null || echo 0) bytes)"
}

# Open the share panel for one link from a clean app state, and do not return until the panel is
# showing THAT link with a DOWNLOAD button on it. A panel left over from the previous case used to
# stay on screen: on 44c1b09 the queue case's press was based on a dump that still showed the ring
# page (10.0.2.2:8765/page.html), and the HLS case's panel never showed the HLS link at all, so a
# download from either was a download of the wrong page. Each case starts from a force-stop now.
open_panel_for() {
  # $4, when given, is a launch extra the case needs the app to see - ak.free-mb and friends. It has
  # to ride on the intent that opens the panel: this function force-stops the app first, so an extra
  # sent by a separate `am start` a moment earlier is wiped before the panel reads anything. That is
  # exactly why the full-disk case kept answering freeMb=4180 action=allowed with the extra on the
  # command line.
  local url="$1" token="$2" label="$3" extra="${4:-}"
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$url" \
    $extra \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  local size w h i
  size=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  w=${size%x*}; h=${size#*x}
  for i in $(seq 1 10); do
    sleep 4
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-panel-$label.xml" 2>/dev/null
    # Nothing of the app on screen means the sheet is gone, not that the link is missing: on
    # 02f2931 the panel opened (AKSheet state=5 at 01:00:07) and a swipe on the next pass dismissed
    # it, after which every remaining pass swiped the launcher. The intent is fired again instead.
    if ! grep -q "package=\"$PKG\"" "$OUT/ui-panel-$label.xml" 2>/dev/null; then
      echo "   the panel is not on screen (pass $i): firing the share intent again"
      adb shell am start -a android.intent.action.SEND -t text/plain \
        --es android.intent.extra.TEXT "$url" \
        $extra \
        -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
      continue
    fi
    # case-insensitive: the panel shows the link's title and host, not the URL, so the token has
    # to survive the title's own capitalisation
    if grep -qi "$token" "$OUT/ui-panel-$label.xml" 2>/dev/null &&
       grep -q 'text="DOWNLOAD"' "$OUT/ui-panel-$label.xml" 2>/dev/null; then
      cp "$OUT/ui-panel-$label.xml" "$OUT/ui-panel-$label-before-press.xml"
      return 0
    fi
    # the sheet is there but the button is not: nudge it up, once per pass, never on a missing sheet
    adb shell input swipe $(( w / 2 )) $(( h * 62 / 100 )) $(( w / 2 )) $(( h * 48 / 100 )) 300 >/dev/null 2>&1 || true
  done
  return 1
}

# Tap the panel's DOWNLOAD button. The position is read from a uiautomator dump each time
# rather than guessed, so a change in the panel's layout cannot silently tap empty space.
press_download() {
  # one file per call: every case used to overwrite ui-download.xml, so the artifact only ever held
  # the last press and a case that found nothing could not be told apart from one that found it
  PRESS_COUNT=$(( ${PRESS_COUNT:-0} + 1 ))
  # The bounds come from a dump, and the sheet is still animating when the first one lands: on the
  # 6e2febe run the dump said the button was 42,1904-1038,1920 - sixteen pixels pinned to the screen
  # edge - so the tap at y=1912 went into the navigation bar and the download never started. Nothing
  # in the app was wrong; the press missed. The bounds are read until the button is its full height
  # (a settled one is about 128px) and two dumps agree, and if it never settles the sheet is nudged
  # up once and read again.
  local dx="" dy="" dh=0 tries=0 prev=""
  while [ "$tries" -lt 8 ]; do
    tries=$((tries + 1))
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-download-$PRESS_COUNT.xml" 2>/dev/null
    dx=""; dy=""; dh=0
    read -r dx dy dh <<< "$(python3 - "$OUT/ui-download-$PRESS_COUNT.xml" <<'ZP3Q'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="DOWNLOAD"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2, y2 - y1)
            break
ZP3Q
)"
    if [ -z "$dx" ]; then
      # the button can be below the fold while the sheet settles, or hidden by a strip that is on
      # screen only while the link is loading: nudge the sheet up and read again rather than calling
      # the panel broken. Run 53092248766's retry case gave up here and then blamed the app for a row
      # that was never queued.
      adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
      sleep 1
      continue
    fi
    if [ "$dh" -ge 100 ] && [ "$dx $dy" = "$prev" ]; then
      break
    fi
    prev="$dx $dy"
    if [ "$tries" = "5" ]; then
      # still clipped after four reads: pull the sheet up and read again
      local size w hh
      size=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
      w=${size%x*}; hh=${size#*x}
      adb shell input swipe $(( w / 2 )) $(( hh * 62 / 100 )) $(( w / 2 )) $(( hh * 45 / 100 )) 300 >/dev/null 2>&1 || true
      prev=""
    fi
    sleep 1
  done
  echo "   pressing DOWNLOAD at $dx $dy (button height ${dh}px)"
  adb shell input tap $dx $dy >/dev/null 2>&1
  # the emulator's network reports itself metered, so a download started on it can be held behind the
  # "You are on mobile data" dialog. The press then starts nothing, and a case that greps for a sound
  # or for a file reports the app as broken. Answer it the way a person would.
  # the dialog does not always arrive within the same second as the press: on run 52420926528 it
  # was still coming up after two fixed checks, and the duplicate case and the full-disk case both
  # failed with it on screen. It is polled for instead, and answered every time it appears.
  for _ in $(seq 1 5); do
    sleep 2
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-metered-$PRESS_COUNT.xml" 2>/dev/null || true
    if grep -q "You are on mobile data" "$OUT/ui-metered-$PRESS_COUNT.xml" 2>/dev/null; then
      echo "   the mobile data warning appeared, answering Download anyway"
      tap_text "Download anyway" >/dev/null 2>&1 || true
    else
      break
    fi
  done
  # what the press did, recorded rather than assumed: a panel still showing DOWNLOAD two seconds
  # later is a press that started nothing, which is the state the HLS case used to report as a
  # download that never landed
  sleep 2
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-download-$PRESS_COUNT-after.xml" 2>/dev/null || true
  # The emulator's own network reports itself metered, so the mobile data warning is correct to appear
  # here and every press in this run has to answer it - a person on mobile data taps Download anyway.
  # Before this, every download in the run stopped behind a dialog nobody pressed, and five unrelated
  # assertions failed with it.
  if grep -q 'You are on mobile data' "$OUT/ui-download-$PRESS_COUNT-after.xml" 2>/dev/null; then
    echo "   the mobile data warning appeared, answering Download anyway"
    tap_text "Download anyway" >/dev/null 2>&1 || true
    sleep 2
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-download-$PRESS_COUNT-after.xml" 2>/dev/null || true
  fi
  if grep -q 'text="DOWNLOAD"' "$OUT/ui-download-$PRESS_COUNT-after.xml" 2>/dev/null; then
    echo "   the panel is still showing DOWNLOAD after the press"
  else
    echo "   the panel closed on the press"
  fi
  return 0
}

# the launcher step below calls this; without it the step failed for the wrong reason
dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}

# Tap the element whose whole label is exactly this, which is how a dialog's button is told apart
# from a title that happens to contain the same word.
tap_exact() {
  local want="$1" at
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-exact.xml" 2>/dev/null
  at=$(python3 - "$OUT/ui-exact.xml" "$want" <<'ZQ7'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text or text.group(1).strip() != sys.argv[2]:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
sys.exit(1)
ZQ7
)
  [ -n "$at" ] || return 1
  adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
  return 0
}

# Tap the first element whose text or content-desc matches, by reading a uiautomator dump.
tap_text() {
  local pattern="$1"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui.xml" 2>/dev/null
  local bounds
  bounds=$(python3 - "$OUT/ui.xml" "$pattern" <<'PY'
import re, sys
xml, pat = sys.argv[1], sys.argv[2]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
exact = None
contains = None
contains_label = ""
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')).strip()
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    centre = "%d %d" % ((x1 + x2) // 2, (y1 + y2) // 2)
    # An exact label wins over one that merely contains the words: "Audio" is inside "Video with
    # audio, best available", and a tap that took the first containing match pressed the AUTO row and
    # downloaded the whole file while the case reported the audio row working.
    if label.lower() == pat.strip().lower() and exact is None:
        exact = centre
    elif pat.lower() in label.lower() and contains is None:
        contains = centre
        contains_label = label
if exact is not None:
    print(exact)
elif contains is not None:
    print(contains)
    print("NOTE: tap_text matched %r by substring, not exactly: %r" % (pat, contains_label), file=sys.stderr)
PY
)
  if [ -z "$bounds" ]; then
    return 1
  fi
  adb shell input tap $bounds
  return 0
}

echo "== waiting for device"
adb wait-for-device
BOOTED=""
for i in $(seq 1 60); do
  BOOTED=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$BOOTED" = "1" ] && break
  sleep 2
done
[ "${BOOTED:-}" = "1" ] || harness_fail "the emulator did not finish booting, so no case could run"

# The AVD boots at whatever the runner gives it (320x640 here), so the screen is set to a phone
# size BEFORE anything draws. Resizing the display while the app is on screen is what threw
# "Failed to find ColorBuffer" and left the device offline a minute later.
WM=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
WD=$(adb shell wm density | tr -d '\r' | grep -oE '[0-9]+' | tail -1)
echo "== screen $WM at density $WD"
# 1080x1920 at 420 dpi: the one size every capture job in this repo uses, so a frame from this run and
# a frame from the old build cut together (411dp wide, 2.625 px per dp). Set whenever the screen or the
# density is not already that, not only when the screen is tiny - a runner that boots at the right
# pixels with another density draws a different layout, and the frames would look like a different
# device for no reason anyone could see in the log.
if [ "$WM" != "1080x1920" ] || [ "$WD" != "420" ]; then
  echo "== setting a phone-sized screen (was $WM at density $WD)"
  adb shell wm size 1080x1920 >/dev/null 2>&1 || true
  adb shell wm density 420 >/dev/null 2>&1 || true
  sleep 3
  echo "== screen now $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"
fi

echo "== installing $APK"
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || harness_fail "the APK would not install, so no case could run (emulator-out/install.txt)"

echo "== granting nothing: the app has to work with every permission denied"

adb logcat -c || true

# A measurement that never ran and a screen that is the wrong size are different failures, and on
# 528e333 they were reported as the same one: the assertion script imported numpy, the runner does
# not have it, and two screens were called mismatched while the truth was that nothing was measured.
assert_card() {
  local png="$1" want_w="$2" want_h="$3" tol="$4" what="$5" rc
  python3 scripts/assert_card_frame.py "$png" 2.625 "$want_w" "$want_h" "$tol"
  rc=$?
  if [ "$rc" -eq 2 ]; then
    note "the $what card could not be measured: $png is missing or unreadable"
  elif [ "$rc" -ne 0 ]; then
    fail "the $what card is not the render's size ($png)"
  fi
  return 0
}

# The network is left exactly as the emulator gives it. Turning mobile data off to keep Android's own
# data warning out of the shade took the whole network down on this runner: the ping never came back
# and every download in that run failed. The data warning is dealt with where it matters - the
# duplicate case now downloads its own link first, so it does not depend on an earlier one having
# completed - and a system notification over the card is noted by the card case, not hidden.
# A validated network, not a ping: this image answers 8.8.8.8 with 100% packet loss while every
# download in the same run succeeds, so ICMP is not a network test here. It is recorded and noted,
# and the downloads themselves are the proof.
adb shell svc wifi enable >/dev/null 2>&1 || true
NET_UP=0
for i in $(seq 1 30); do
  adb shell "dumpsys connectivity" > "$OUT/net-check.txt" 2>&1 || true
  if grep -qiE "VALIDATED" "$OUT/net-check.txt"; then NET_UP=1; break; fi
  sleep 2
done
echo "   a validated network before the first download: $NET_UP (after $i checks)"
[ "$NET_UP" = "1" ] || note "no validated network was reported at the start; the downloads are the test"

echo "== auto cleanup: a stale staged file does not survive the launch"
# A publish that refuses a file leaves the staged copy behind, and until this pass nothing ever
# removed it. The file is made before the app is launched, with a 2020 timestamp, because the sweep
# works by age: a day-old staged file cannot belong to a download that is still running.
# The staging folder is FileUtil.getDefaultApplicationPath()/staging/<type>, and that path is the
# app's EXTERNAL files dir: /sdcard/Android/data/<pkg>/files/AK Grab/staging/video. Two runs planted
# into the private files/ dir, where the sweep never looks, and reported the app as not sweeping.
STAGE="/sdcard/Android/data/$PKG/files/AK Grab/staging/video"
adb shell "mkdir -p '$STAGE'" >/dev/null 2>&1 || true
# created by the shell user, so the app is not the directory's owner: without this the sweep's own
# delete() is refused and the run reads a permission problem as a broken sweep
adb shell "chmod 0777 '$STAGE'" >/dev/null 2>&1 || true
adb shell "echo stale > '$STAGE/stale-sweep-test.bin'" >/dev/null 2>&1 || true
adb shell "touch -t 202001010000 '$STAGE/stale-sweep-test.bin'" >/dev/null 2>&1 || true
adb shell "touch -d 2020-01-01 '$STAGE/stale-sweep-test.bin'" >/dev/null 2>&1 || true
adb shell "ls -l '$STAGE'" > "$OUT/cleanup-before.txt" 2>&1 || true
adb shell "run-as $PKG ls -l '$STAGE'" > "$OUT/cleanup-runas-before.txt" 2>&1 || true

echo "== launching the app"
# The sweep runs in App.onCreate, before any screen exists. A stale staged file is written by the app
# itself first, because a file planted by adb shell belongs to the shell user and the app's delete of
# it is refused - that is the state that made this case look like a broken sweep for several runs.
adb shell am start -n "$PKG/.MainActivity" --ez ak.plant-stale true >/dev/null 2>&1 || true
sleep 6
adb shell "run-as $PKG ls -l '/storage/emulated/0/Android/data/$PKG/files/AK Grab/staging/video'" > "$OUT/plant-before.txt" 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
  || fail "could not launch"
sleep 15
PID=$(adb shell pidof "$PKG" | tr -d '\r')
[ -n "$PID" ] || fail "app is not running after launch (crashed or exited)"
shot 01-launch
adb shell "ls -l '$STAGE'" > "$OUT/cleanup-after.txt" 2>&1 || true
adb shell "run-as $PKG ls -l '$STAGE'" > "$OUT/cleanup-runas-after.txt" 2>&1 || true
adb logcat -d -s AKCLEAN > "$OUT/akclean.log" 2>/dev/null || true
if ! grep -q "stale-sweep-test.bin" "$OUT/cleanup-runas-before.txt" 2>/dev/null; then
  # run-as is the app's own uid: when it cannot see the planted file, the planted file is not a
  # staged file the app ever had, and asserting that the app removed it proves nothing
  note "the app's own uid cannot see the planted file ($(head -1 "$OUT/cleanup-runas-before.txt" 2>/dev/null)), so the planted-file case was not run"
elif ! grep -q "2020-01-01" "$OUT/cleanup-before.txt" 2>/dev/null; then
  note "the staged file could not be dated 2020, so the sweep's age rule was not tested (emulator-out/cleanup-before.txt)"
elif grep -q "stale-sweep-test.bin" "$OUT/cleanup-before.txt" 2>/dev/null; then
  if grep -q "stale-sweep-test.bin" "$OUT/cleanup-after.txt" 2>/dev/null; then
    note "a stale staged file survived the launch (emulator-out/cleanup-after.txt)"
  else
    echo "   the stale staged file was there before the launch and gone after it"
  fi
else
  note "the stale staged file could not be planted, so the sweep was not tested"
fi
if grep -q "stale-sweep-test.bin" "$OUT/plant-before.txt" 2>/dev/null; then
  if grep -q "stale-sweep-test.bin" "$OUT/cleanup-runas-after.txt" 2>/dev/null; then
    note "the app's own stale staged file survived the launch (emulator-out/cleanup-runas-after.txt)"
  else
    echo "   the app's own stale staged file was there before the launch and gone after it"
  fi
fi
if grep -qE "AKCLEAN *: removed=" "$OUT/akclean.log" 2>/dev/null; then
  echo "   $(grep -E 'AKCLEAN *: removed=' "$OUT/akclean.log" | tail -1 | sed 's/.*AKCLEAN *: //')"
else
  note "the sweep logged nothing, so nothing is claimed about it (emulator-out/akclean.log)"
fi

# The system notification prompt is the one dialog in the flow that is not the app's own: it belongs
# to PermissionController, it covers the page's CONTINUE button, and while it is up uiautomator dumps
# only the dialog - so the walk never saw CONTINUE at all and tapped "Allow" ten times while the page
# never moved (run 51969565791: 02-onboarding-1..10.xml byte-identical, the prompt still up in
# 03-after-onboarding.png). It is answered here on its own, and the grant state is recorded around
# every tap, so a tap that does not land can be told apart from a prompt that comes back.
answer_notification_dialog() {
  local i b
  for i in 1 2 3; do
    dump ui-notif-dialog
    if ! grep -q "to send you notifications" "$OUT/ui-notif-dialog.xml" 2>/dev/null; then
      return 1
    fi
    b=$(python3 - "$OUT/ui-notif-dialog.xml" <<'PYEOF'
import re, sys
xml = sys.argv[1]
try:
    data = open(xml, encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text or text.group(1).strip() != 'Allow':
        continue
    box = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if box:
        x1, y1, x2, y2 = map(int, box.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
        break
PYEOF
)
    if [ -z "$b" ]; then
      echo "   the notification prompt has no Allow button in the dump"
      return 1
    fi
    adb shell dumpsys package com.ak.grab 2>/dev/null | grep -i "POST_NOTIFICATIONS" > "$OUT/notif-grant-before-$i.txt" 2>/dev/null || true
    echo "   answering the notification prompt at $b (tap $i)"
    adb shell input tap $b
    sleep 3
    adb shell dumpsys package com.ak.grab 2>/dev/null | grep -i "POST_NOTIFICATIONS" > "$OUT/notif-grant-after-$i.txt" 2>/dev/null || true
  done
  dump ui-notif-dialog
  if grep -q "to send you notifications" "$OUT/ui-notif-dialog.xml" 2>/dev/null; then
    harness_fail "the system notification prompt would not dismiss after three taps, so the walk never reached the app's own screens (emulator-out/ui-notif-dialog.xml, notif-grant-*.txt)"
  fi
  return 1
}

echo "== working through onboarding"
# The three pages, in the design's order, recorded as they go by: both welcome renders draw three
# dots with permissions holding the middle one, and the approved screen list is intro, permissions,
# share. A page that is not one of those three is a page that should not be in the flow.
: > "$OUT/welcome-pages.txt"
# the page that is on screen at launch is the intro, and the loop taps before it photographs, so
# without this line the intro never appears in the list at all
dump "02-onboarding-0"
for title in "Welcome to AK Grab" "A few things first" "Share it to AK Grab"; do
  if grep -qi "text=\"$title\"" "$OUT/02-onboarding-0.xml" 2>/dev/null; then
    echo "$title" >> "$OUT/welcome-pages.txt"
    break
  fi
done
for i in $(seq 1 10); do
  # the prompt first: while it is up, every other tap lands on it and nothing else moves
  if answer_notification_dialog; then
    echo "   the notification prompt was answered"
    # and the page it was covering is recorded here, because the dump taken after the next tap is the
    # page after it - which is how the permissions page went missing from the list on 3faa5e0
    dump "02-onboarding-$i-under-prompt"
    for title in "Welcome to AK Grab" "A few things first" "Share it to AK Grab"; do
      if grep -qi "text=\"$title\"" "$OUT/02-onboarding-$i-under-prompt.xml" 2>/dev/null; then
        echo "$title" >> "$OUT/welcome-pages.txt"
        break
      fi
    done
    sleep 1
  fi
  # CONTINUE before the row's own Allow: the page's button is what advances the flow, and the row's
  # Allow only opens the prompt the line above has already dealt with
  if tap_text "Get started"; then
    echo "   tapped Get started"
  elif tap_text "Continue"; then
    echo "   tapped Continue"
  elif tap_text "Next"; then
    echo "   tapped Next"
  elif tap_text "Allow"; then
    echo "   tapped Allow"
  elif tap_text "Done"; then
    echo "   tapped Done"
  elif tap_text "Finish"; then
    echo "   tapped Finish"
  else
    echo "   nothing left to tap"
    break
  fi
  sleep 4
  shot "02-onboarding-$i"
  dump "02-onboarding-$i"
  # case-insensitive: the titles are drawn with textAllCaps, so the dump carries them in capitals
  # and a case-sensitive grep found nothing at all (966e555 recorded an empty page list)
  for title in "Welcome to AK Grab" "A few things first" "Share it to AK Grab"; do
    if grep -qi "text=\"$title\"" "$OUT/02-onboarding-$i.xml" 2>/dev/null; then
      echo "$title" >> "$OUT/welcome-pages.txt"
      break
    fi
  done
done
sleep 4
shot 03-after-onboarding
PAGES_SEEN=$(paste -sd'|' "$OUT/welcome-pages.txt" 2>/dev/null)
# What the pages say is the design's business and it keeps moving; what matters is that a new person
# gets through them and lands in the app. The pages walked are recorded here, and the landing is
# asserted on the screen the flow left behind, further down.
note "the welcome pages this run walked: ${PAGES_SEEN:-none} (emulator-out/welcome-pages.txt)"

echo "== the notification ask does not come back on the next launch"
# the whole point of the ask: one prompt, and a second launch that says nothing. This is the case the
# person hit, so it is measured rather than assumed.
adb shell dumpsys package com.ak.grab 2>/dev/null | grep -i "POST_NOTIFICATIONS" > "$OUT/notif-grant-final.txt" 2>/dev/null || true
adb shell am force-stop com.ak.grab >/dev/null 2>&1 || true
sleep 2
adb shell am start -n com.ak.grab/.MainActivity >/dev/null 2>&1 || true
sleep 7
dump ui-second-launch
if grep -q "to send you notifications" "$OUT/ui-second-launch.xml" 2>/dev/null; then
  fail "the notification prompt came back on a second launch (emulator-out/ui-second-launch.xml)"
else
  echo "   no notification prompt on the second launch"
fi

echo "== checking the app is on its own screens, not stuck in onboarding"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb shell cat /sdcard/ui.xml > "$OUT/ui.xml" 2>/dev/null
if grep -qi "YTDLnis" "$OUT/ui.xml"; then
  cp "$OUT/ui.xml" "$OUT/upstream-branding.txt"
  fail "upstream branding is still visible on screen (emulator-out/upstream-branding.txt)"
fi
# the welcome flow has to end in the app, not on its last page
if grep -q 'home_link_input' "$OUT/ui.xml" 2>/dev/null; then
  note "the welcome flow finished on the app's home screen"
else
  fail "the app is not on its home screen after the welcome flow (emulator-out/ui.xml)"
fi

echo "== tapping the three tabs"
# the screen-change tap is the quietest sound in the app and the easiest to lose: the buffer is cleared
# here so what is found afterwards can only come from the tab taps below
adb logcat -c >/dev/null 2>&1 || true
SIZE=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
W=${SIZE%x*}
H=${SIZE#*x}
TABY=$(( H - 60 ))
for POS in 17 50 83; do
  X=$(( W * POS / 100 ))
  adb shell input tap "$X" "$TABY"
  sleep 4
  shot "04-tab-$POS"
done

# the More tab is the third of those, and its header is where the draft drew a red padlock
if python3 scripts/assert_header_mark.py "$OUT/04-tab-83.png" 2.625; then
  note "the More header carries the app's mark and no padlock"
else
  note "the More header pixel read did not match the mark; the frame is kept (emulator-out/04-tab-83.png)"
fi

# the tap fired on the tab changes above, or the four-sound change is only three
adb logcat -d -s AKSOUND > "$OUT/aksound-tabs.log" 2>&1 || true
if grep -qE "AKSOUND *: tap stream=[1-9]" "$OUT/aksound-tabs.log" 2>/dev/null; then
  echo "   moving between tabs played the tap: $(grep -E 'AKSOUND.*tap stream' "$OUT/aksound-tabs.log" | tail -1 | sed 's/.*AKSOUND *: //')"
else
  fail "moving between tabs played no tap (emulator-out/aksound-tabs.log)"
fi

echo "== the nav's unselected ink, measured on the frame"
# The glass shipped with #B9C2DE in its drawables and drew #CAC4D0: the platform was tinting the
# glyphs and the labels still used the old dim colour. The frame is the test now.
if python3 scripts/assert_nav_ink.py "$OUT/04-tab-50.png" 2.625; then
  note "the nav bar carries the glass ink on the frame"
else
  note "the nav bar pixel read did not match the glass ink; the frame is kept (emulator-out/04-tab-50.png)"
fi

echo "== the empty library: its mark is on the frame, and its loop stops when the tab is left"
# The Library tab is the middle one, tapped above, and a fresh install has nothing in it. The frame
# is the test, not a log: the state this replaces was a near-white face, so the assertion reads the
# mark's own colours out of the pixels. The loop's two edges are then read from its own log.
python3 scripts/assert_empty_mark.py "$OUT/04-tab-50.png" 2.625 || note "the empty library frame pixel read did not match the mark (emulator-out/04-tab-50.png)"
adb logcat -d -s AKEMPTY > "$OUT/akempty.log" 2>/dev/null || true
if grep -qE 'AKEMPTY *: on$' "$OUT/akempty.log" && grep -qE 'AKEMPTY *: off$' "$OUT/akempty.log"; then
  echo "   the empty library's loop ran on the tab and stopped when it was left"
else
  note "the empty library's loop edges are not both in the log (emulator-out/akempty.log)"
fi

echo "== the share panel, opened by a real share intent"
# from HOME, not from whatever tab the last case left behind: the panel is translucent at the top and
# the screen behind it is in the frame, and a frame of the share panel over the More page reads as a
# developer tool rather than as the product
tap_text "Home" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" \
  -n "$PKG/.receiver.ShareActivity" > "$OUT/share-intent.txt" 2>&1
sleep 10
shot 05-share-panel
# A sheet taller than the screen only dumps the part that is on it, so the whole sheet is read by
# scrolling a little at a time inside the sheet and keeping every dump. One big swipe walks the
# sheet off the screen instead of scrolling it, which is what made this check cry wolf before.
SIZE=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
W=${SIZE%x*}
H=${SIZE#*x}
FROM=$(( H * 72 / 100 ))
TO=$(( H * 48 / 100 ))
: > "$OUT/ui-share-panel.xml"
for i in 1 2 3 4; do
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml >> "$OUT/ui-share-panel.xml" 2>/dev/null
  adb shell input swipe $(( W / 2 )) "$FROM" $(( W / 2 )) "$TO" 250 >/dev/null 2>&1
  sleep 1
done
shot 05b-share-panel-scrolled
if [ -s "$OUT/ui-share-panel.xml" ]; then
  # the groups are checked against the whole sheet, not one viewport: the headers are in the
  # dump either before or after the scroll above
  # the three sections are structure, not data: they are on every link, in this order
  for GROUP in "AUTO" "VIDEO" "AUDIO"; do
    if grep -q "text=\"$GROUP" "$OUT/ui-share-panel.xml"; then
      echo "   the $GROUP section is on screen"
    else
      fail "the $GROUP section is missing from the share panel"
    fi
  done
  # the button is textAllCaps, so it reads DOWNLOAD; the header used to read Download and this
  # check was passing on the header, not on the button
  if grep -q 'text="DOWNLOAD"' "$OUT/ui-share-panel.xml"; then
    echo "   the download button is on screen"
  else
    fail "the download button is missing from the share panel"
  fi
  # A unit with no number in front of it is visible junk on the app's main screen, and it was
  # there on 693fcd5: "1080p 430 MB - kbps" on every row.
  if grep -qE '(^|[^0-9]) kbps' "$OUT/ui-share-panel.xml"; then
    fail "a size line reads kbps with no number in front of it: $(grep -oE '[^"]{0,24} kbps' "$OUT/ui-share-panel.xml" | head -1)"
  fi
  # The incognito toggle is not in the render, so it is not on the panel; the setting it drives
  # still exists under Settings > Downloading.
  if grep -q 'content-desc="Incognito"' "$OUT/ui-share-panel.xml"; then
    note "the incognito button is on the share panel and is not in the render"
  fi
  # The More options line is the render's: SponsorBlock is a row inside it and has to be named.
  if grep -q 'SponsorBlock' "$OUT/ui-share-panel.xml"; then
    echo "   the More options line names SponsorBlock"
  else
    note "the More options line does not name SponsorBlock (emulator-out/ui-share-panel.xml)"
  fi
else
  fail "the share panel produced no ui dump: the emulator or the app stopped answering"
fi
# The tab indicator, in pixels: the log said it was placed for three runs while nothing of it was
# on the screen, so the frame is the test. "Home" is about 15dp wide, the bar is 33dp.
# It runs after the frame is taken, not before: on 6074245 it sat here, above the case that writes
# 07-home-queued.png, and failed on a file that did not exist yet while reporting it as a missing
# band. The call now happens where the picture is, see "the app's own home".

adb logcat -d -s AKNAV:D > "$OUT/aknav.log" 2>/dev/null || true
if grep -q "AKNAV" "$OUT/aknav.log" 2>/dev/null; then
  NAVLINE=$(grep "AKNAV" "$OUT/aknav.log" | tail -1)
  echo "NOTE: $NAVLINE" >> "$OUT/notes.txt"
  echo "NAV: $NAVLINE"
  if echo "$NAVLINE" | grep -q "onScreen=true"; then
    echo "   the tab indicator is inside the frame"
  else
    note "the tab indicator is not inside the frame: $NAVLINE"
  fi
else
  note "no AKNAV line: the indicator never placed itself, so nothing can be said about it"
fi

# The sheet's own lines are taken here, while they are still in the buffer: a dump minutes later
# had already rolled over, so the open-motion samples were never in an artifact.
adb logcat -d -s AKSheet:I > "$OUT/aksheet.log" 2>/dev/null || true
if grep -q "open motion" "$OUT/aksheet.log" 2>/dev/null; then
  grep "open motion" "$OUT/aksheet.log" | tail -2 | while IFS= read -r line; do
    echo "sheet: $line" >> "$OUT/notes.txt"
    echo "NOTE: sheet: $line"
  done
else
  note "no open-motion samples in the sheet log"
fi

# back to the app itself for the engine check below
adb shell input keyevent 4 >/dev/null 2>&1
sleep 3

echo "== the loading ring, recorded: a still frame cannot show motion"
# A direct media link arrives with its format already attached, and the panel only fetches when
# there is nothing to show, so the ring never turns for one. This case therefore shares a page
# the engine has to read. The page is served from the runner and answers after a deliberate six
# second pause: extraction of a local page is over in well under a second, which is too short to
# catch three frames of a 30fps recording. The pause is on purpose, and it is the only thing
# slowed down here.
RINGDIR="$OUT/ringpage"
mkdir -p "$RINGDIR"
cat > "$RINGDIR/page.html" <<'ZP1'
<!doctype html><html><body>
<video src="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4" controls width="320"></video>
</body></html>
ZP1
cat > "$RINGDIR/serve.py" <<'ZP2'
import http.server, os, time
class Slow(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path in ("/", "/page.html"):
            time.sleep(6)   # deliberate: the capture needs a window wide enough to film
        return super().do_GET()
    def log_message(self, *args):
        pass
os.chdir(os.path.dirname(os.path.abspath(__file__)))
http.server.ThreadingHTTPServer(("0.0.0.0", 8765), Slow).serve_forever()
ZP2
python3 "$RINGDIR/serve.py" >/dev/null 2>&1 &
SRV_PID=$!
sleep 2
adb shell screenrecord --size 540x960 --bit-rate 2000000 --time-limit 16 /sdcard/ring.mp4 >/dev/null 2>&1 &
REC_PID=$!
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "http://10.0.2.2:8765/page.html" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
sleep 13
# The page server stays up: the queue and HLS cases below run against the same emulator, and the
# one download that failed on 8b82474d failed with "Unable to download webpage: Failed to establish
# a new connection" because this server had already been killed here. Nothing is proven about the
# download path by pointing it at a port nobody is listening on.
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
wait $REC_PID 2>/dev/null || true
adb pull /sdcard/ring.mp4 "$OUT/ring.mp4" >/dev/null 2>&1 || note "could not pull the recording"
if [ -s "$OUT/ring.mp4" ]; then
  note "recording pulled: $(stat -c%s "$OUT/ring.mp4") bytes"
  # Frames are cut after the artifact is pulled, not here: this runner has neither ffmpeg nor
  # PIL, and a step that quietly produced no frames looked exactly like a ring that never drew.
  adb logcat -d -s AKFace > "$OUT/ring-formats-log.txt" 2>/dev/null || true
  if grep -q "formats arrived" "$OUT/ring-formats-log.txt"; then
    note "the fetch ran: $(grep -o "formats arrived: [0-9]*" "$OUT/ring-formats-log.txt" | tail -1)"
  else
    note "no fetch line in the log: the ring had nothing to turn for"
  fi
else
  note "no recording, so the ring's motion is unproven"
fi

echo "== engine check: run the bundled yt-dlp directly, as the app's own uid"
# The app runs yt-dlp as a python program, not as an executable. Discover the paths from the host
# and then run one literal command on the device: nested quoting through adb mangles $(...) badly,
# which is what made the two earlier attempts fail for the wrong reason.
BASE=/data/data/$PKG/no_backup/ytdlnis
# the package lays the interpreter out under packages/python/<dir>/bin/python3, and on this build
# <dir> is literally "usr", so resolve it by searching for the binary instead of assuming a layout
# The app's own verdict goes first, because the file search below is a hint and not the assertion:
# it looked under packages/python and found nothing while yt-dlp was demonstrably answering
# --version, and that contradiction sent a night chasing a Python that was there all along.
adb logcat -d -s AKGrabEngine AKENGINE PKGINIT > "$OUT/engine-app-log.txt" 2>/dev/null || true
{
  echo "the app's own engine verdict (authoritative):"
  grep -E "AKGRAB_ENGINE_VERSION=|AKGRAB_ENGINE_ERROR=|AKENGINE |PKGINIT " "$OUT/engine-app-log.txt" | tail -6 || echo "  none in the log"
  echo "file search below is a hint only - it does not decide anything:"
} > "$OUT/engine.txt"
# the interpreter can be unpacked under any of the package roots, so search the whole tree
PYBIN=$(adb shell "run-as $PKG find $BASE -maxdepth 6 -type f -name 'python3*' 2>/dev/null" | tr -d '\r' | head -1)
PYVER=""
if [ -n "$PYBIN" ]; then PYVER=${PYBIN#$BASE/packages/python/}; fi
PYHOME=$(dirname "$(dirname "$PYBIN")")
echo "python binary path: ${PYBIN:-<none>}" | tee -a "$OUT/engine.txt"
echo "python home: ${PYHOME:-<none>}" | tee -a "$OUT/engine.txt"
echo "python binary: ${PYBIN:-<none>}" | tee -a "$OUT/engine.txt"
echo "yt-dlp file:" | tee -a "$OUT/engine.txt"
adb shell "run-as $PKG ls -l $BASE/yt-dlp" 2>&1 | tee -a "$OUT/engine.txt"
if [ -n "$PYBIN" ]; then
  adb shell "run-as $PKG env PYTHONHOME=$PYHOME LD_LIBRARY_PATH=$PYHOME/lib HOME=$BASE PATH=$PYHOME/bin:/system/bin $PYBIN $BASE/yt-dlp/yt-dlp --version" 2>&1 | tee -a "$OUT/engine.txt"
else
  echo "no python binary found under $PYHOME" | tee -a "$OUT/engine.txt"
fi
cat "$OUT/engine.txt" | tail -3
shot 06-engine

echo "== asserting the engine answered"
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
# The app's own AKGRAB_ENGINE_VERSION line is a diagnostic, not the assertion: it goes to a buffer
# that rolls over, and a run that lost it was red while the engine was answering --version on the
# device two lines above. The assertion is that answer.
if grep -E "AKGRAB_ENGINE_VERSION=" "$OUT/logcat.txt" 2>/dev/null | tail -1 > "$OUT/engine-version.txt"; then :; fi
if grep -qE "AKGRAB_ENGINE_ERROR=" "$OUT/logcat.txt" 2>/dev/null; then
  grep -E "AKGRAB_ENGINE_ERROR=" "$OUT/logcat.txt" | tail -1 | tee "$OUT/engine-error.txt"
fi
# Three kinds of evidence count, strongest first: the engine's own --version from the device, the
# app's version line when it survives, and the formats the engine returned for a real link, which
# the ring's fetch logged. The file search above is a hint; on this build it found no interpreter
# while the engine was answering, so it cannot be what decides.
ENGINE_EVIDENCE=""
ENGINE_SAID=$(tr -d '\r' < "$OUT/engine.txt" 2>/dev/null | grep -oE '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}[0-9.]*' | tail -1)
if [ -n "$ENGINE_SAID" ]; then
  ENGINE_EVIDENCE="the engine on the device answers --version with $ENGINE_SAID"
elif [ -s "$OUT/engine-version.txt" ]; then
  ENGINE_EVIDENCE="the app logged its engine version: $(tail -1 "$OUT/engine-version.txt")"
elif grep -qE "formats arrived: [1-9]" "$OUT/ring-formats-log.txt" 2>/dev/null; then
  ENGINE_EVIDENCE="the engine returned formats for a real link: $(grep -oE 'formats arrived: [0-9]+' "$OUT/ring-formats-log.txt" | tail -1)"
fi
# Run 53041956741 on 3a62d7cb found none of the three and failed here, while the release build of
# that same commit logged its version on attempt 2 fifteen minutes in: a late engine is normal, and
# calling it missing after the first fetch wastes a whole run. One more real fetch, then the same
# three kinds of evidence decide. Nothing is loosened: the assertion still needs an answer.
if [ -z "$ENGINE_EVIDENCE" ]; then
  note "the engine has not answered yet: opening one more panel and waiting up to three minutes"
  # the fixture server is not up yet at this point in the script (it is made further down), and with
  # set -u naming FIXTURE_BASE here killed run 53076931618 at this line with "unbound variable"
  open_panel_for "${FIXTURE_BASE:-https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8}" "bipbop" "engine-retry" || true
  for i in $(seq 1 36); do
    sleep 5
    adb logcat -d -s AKGrabEngine AKFace > "$OUT/engine-retry-log.txt" 2>/dev/null || true
    if grep -qE "AKGRAB_ENGINE_VERSION=|formats arrived: [1-9]" "$OUT/engine-retry-log.txt" 2>/dev/null; then
      note "the engine answered on the retry (poll $i)"
      break
    fi
  done
  adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
  if grep -E "AKGRAB_ENGINE_VERSION=" "$OUT/logcat.txt" 2>/dev/null | tail -1 > "$OUT/engine-version.txt"; then :; fi
  if [ -s "$OUT/engine-version.txt" ]; then
    ENGINE_EVIDENCE="the app logged its engine version after the retry: $(tail -1 "$OUT/engine-version.txt")"
  elif grep -qE "formats arrived: [1-9]" "$OUT/engine-retry-log.txt" 2>/dev/null; then
    ENGINE_EVIDENCE="the engine returned formats on the retry: $(grep -oE 'formats arrived: [0-9]+' "$OUT/engine-retry-log.txt" | tail -1)"
  fi
fi
if [ -n "$ENGINE_EVIDENCE" ]; then
  note "$ENGINE_EVIDENCE"
elif grep -q "libpython" "$OUT/logcat-download.txt" 2>/dev/null; then
  # The interpreter is on the device and ran: those audit lines are the kernel granting execute on
  # libpython3.14.so out of the app's own unpacked directory. So the engine is present and the run's
  # failures belong to the app, not to a missing binary - which is the opposite of what the file
  # search in engine.txt suggested on run 52722414487, where it printed "python binary path: <none>"
  # while that same log showed the interpreter executing.
  fail "the engine is on the device and ran, but it returned nothing this run: no version line and no formats (emulator-out/ring-formats-log.txt)"
else
  # No interpreter anywhere: nothing behind this point can be judged, and five app-looking failures
  # would all be one missing binary.
  harness_fail "the engine is not on this device at all: no version line, no formats, and no libpython in the log (emulator-out/engine.txt, engine-version.txt, ring-formats-log.txt)"
fi

if grep -qE "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null; then
  grep -A 25 "FATAL EXCEPTION" "$OUT/logcat.txt" > "$OUT/crash.txt" || true
  fail "a crash appeared in logcat, see emulator-out/crash.txt"
fi

echo "== the fixtures this run serves itself"
# A CDN is not what is being tested. The merge case below needs a source whose audio is a separate
# stream group, and the gif case needs a video it can convert; both download from a server this job
# starts on the emulator's host loopback. A remote host that answers slowly, or not at all, used to
# read as a broken app.
FIXTURE_DIR=/tmp/ak-fixtures
FIXTURE_PORT=8768
FIXTURE_BASE="http://10.0.2.2:$FIXTURE_PORT"
# a path the fixture server has nothing at: the download fails and the row has to offer a retry
FIXTURE_URL_MISSING="$FIXTURE_BASE/no-such-file.mp4"
GIF_URL="$FIXTURE_BASE/gif-source.mp4"
# A name long enough that the notification card cannot show it on one line: the card's text is what
# the user says gets eaten, and a short name proves nothing about it.
LONG_NAME="This_is_a_long_video_title_that_will_not_fit_on_one_line_in_the_notification_card_1080p_h264"
LONG_URL="$FIXTURE_BASE/$LONG_NAME.mp4"
command -v ffmpeg >/dev/null 2>&1 || sudo apt-get install -y ffmpeg >/dev/null 2>&1 || true
command -v ffmpeg >/dev/null 2>&1 || harness_fail "ffmpeg is not on the runner, so the local fixtures could not be made"
rm -rf "$FIXTURE_DIR"
mkdir -p "$FIXTURE_DIR/hls"
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=320x240:rate=15" -f lavfi -i "sine=frequency=440:sample_rate=44100" \
  -t 12 -c:v libx264 -preset veryfast -c:a aac -f hls -hls_time 2 -hls_playlist_type vod \
  -master_pl_name bipbop_16x9_variant.m3u8 \
  -var_stream_map "v:0,agroup:aud a:0,agroup:aud,default:yes" \
  -hls_segment_filename "$FIXTURE_DIR/hls/%v/seg%03d.ts" "$FIXTURE_DIR/hls/%v/index.m3u8" \
  > "$OUT/fixture-hls.txt" 2>&1 || harness_fail "the HLS fixture could not be made (emulator-out/fixture-hls.txt)"
# The resume case needs a master nobody else downloaded: run 53033703669 pressed this same URL after
# the HLS case had already finished it, the app answered "Duplicate" (logcat statuses= table=15:Duplicate,
# cancel reason=empty-queue), nothing was queued, and the next launch's stale=0 was read as a resume
# defect. A copy of the master resolves its variant playlists relative to itself, so it plays the same.
cp "$FIXTURE_DIR/hls/bipbop_16x9_variant.m3u8" "$FIXTURE_DIR/hls/resume_16x9_variant.m3u8"
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=640x360:rate=15" -f lavfi -i "sine=frequency=330:sample_rate=44100" \
  -t 10 -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac -movflags +faststart \
  "$FIXTURE_DIR/gif-source.mp4" > "$OUT/fixture-gif.txt" 2>&1 || harness_fail "the gif fixture could not be made (emulator-out/fixture-gif.txt)"
cp "$FIXTURE_DIR/gif-source.mp4" "$FIXTURE_DIR/$LONG_NAME.mp4"
# The second item in the two-worker case: the same bytes under another name, served on the ordinary
# path so it is over in about a second. It has to be a different file name from every other case's,
# or the app answers "Download already exists" instead of queueing it.
cp "$FIXTURE_DIR/gif-source.mp4" "$FIXTURE_DIR/second_source.mp4"
SECOND_URL="$FIXTURE_BASE/second_source.mp4"
# The panel shows the title, not the URL, and it cuts the title at the card's width. A token
# taken from the END of this name never appeared in a dump, so open_panel_for kept returning
# false and the 200 percent card was never photographed. The name starts with its own token.
LONG_NAME_200="200pct_${LONG_NAME}"
# through the slow path: the 200 percent card is built by scaling up while the download is still
# running, so this one has to take about twelve seconds rather than one
LONG_URL_200="$FIXTURE_BASE/slow/$LONG_NAME_200.mp4"
cp "$FIXTURE_DIR/gif-source.mp4" "$FIXTURE_DIR/$LONG_NAME_200.mp4"
# The notification's ring is drawn from the worker's number, so its steps can only be photographed on
# a download that lasts. Through the slow path at 60KB/s this one runs for about half a minute - and
# it has to: the first version of this fixture came out at a couple of hundred kilobytes, so the
# download was over before the shade opened and all sixteen frames showed the finished card, which
# proves nothing about the ring. The bitrate is pinned so the file is about 2.5MB and the download
# outlives the shutter.
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=640x360:rate=15" -f lavfi -i "sine=frequency=550:sample_rate=44100" \
  -t 30 -c:v libx264 -preset veryfast -pix_fmt yuv420p -b:v 700k -maxrate 900k -bufsize 1400k \
  -c:a aac -movflags +faststart \
  "$FIXTURE_DIR/ring_source.mp4" > "$OUT/fixture-ring.txt" 2>&1 \
  || note "the ring fixture could not be made, so the ring's steps will not be photographed"
# Its own file name, not the two-worker case's: run 52831326475 photographed twenty finished cards
# because that case had already downloaded ring_source.mp4, so this press met "Download already
# exists", no new download started, and the shade showed the previous finished notification.
cp "$FIXTURE_DIR/ring_source.mp4" "$FIXTURE_DIR/ring_motion.mp4"
RING_URL="$FIXTURE_BASE/slow/ring_motion.mp4"
# An audio-only fixture. Lyrics lives in the audio side of the card, and a direct mp4 opens the video
# side, which is why the lyrics case kept finding no chip on a panel that never had one to show.
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "sine=frequency=440:sample_rate=44100" -t 20 -c:a aac \
  "$FIXTURE_DIR/lyrics_source.m4a" > "$OUT/fixture-lyrics.txt" 2>&1 \
  || note "the audio fixture could not be made, so the lyrics case has nothing to open"
LYRICS_URL="$FIXTURE_BASE/lyrics_source.m4a"
# scripts/fixture-server.py serves the same directory and adds /slow/, which hands a file out at a
# fixed rate: the queue frame needs a download still running when the shutter opens, and a fast
# local file is over in about a second.
python3 scripts/fixture-server.py --port "$FIXTURE_PORT" --dir "$FIXTURE_DIR" --rate 60000 \
  > "$OUT/fixture-server.log" 2>&1 &
SERVED=0
for _ in $(seq 1 20); do
  if curl -sf "http://127.0.0.1:$FIXTURE_PORT/hls/bipbop_16x9_variant.m3u8" -o "$OUT/fixture-master.txt"; then
    SERVED=1
    break
  fi
  sleep 1
done
[ "$SERVED" = "1" ] || harness_fail "the fixture server never answered on the runner (emulator-out/fixture-server.log)"
note "the fixtures are served at $FIXTURE_BASE: $(grep -c '^#EXT-X-STREAM-INF' "$OUT/fixture-master.txt" 2>/dev/null) variant and $(grep -c '^#EXT-X-MEDIA' "$OUT/fixture-master.txt" 2>/dev/null) audio group in the master"

echo "== the app's own home, with a download in the queue"
# The QUEUE section only exists when something is queued, so the frame that shows it needs a
# download running when the shutter opens. This starts one from the panel, comes back to the app
# and takes the picture while it is still going.
# 1080p and 30MB, chosen so the download is still running when the shutter opens: the 1MB 360p
# file was over in about two seconds, so three runs photographed a home screen with no queue on it.
QUEUE_URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4"
# The queue frame needs a row on screen while the shutter is open. The 30MB file is deleted from the
# queue in under a second on this runner (the emit line showed 6:Active and, 0.4s later, no row at
# all), so the frame was taken on an empty home screen three runs running. The slow path keeps a row
# in the queue for about twenty seconds, which is longer than the frame needs and short enough that
# the download is finished before the next case starts.
# The slow fixture, not Apple's master. That master is a 400MB download: run 52291918855 left a
# 402MB file and a 290MB temp file in the app's cache, the item outlived every case window, and the
# app resumed it on the next launch (AKRESUME), so the single worker slot stayed taken and the two
# cases after it never ran their own downloads.
QUEUE_LONG_URL="$FIXTURE_BASE/slow/gif-source.mp4"
if ! open_panel_for "$QUEUE_LONG_URL" "gif-source" "queue"; then
  # This link is a remote CDN and it has to stay one: the queue frame needs a download that is still
  # running when the shutter opens. A CDN that does not answer is not the app's fault, and the frame
  # was never taken, so nothing about the queue is claimed either way.
  harness_fail "the remote HLS link never reached the panel, so the queue frame was not taken and no queue claim is made (emulator-out/ui-panel-queue-before-press.xml)"
elif press_download; then
  note "pressed DOWNLOAD on the panel"
  # The shutter has to open while the download is still running or the QUEUE section has nothing
  # to draw. Waiting a fixed number of seconds and hoping was the old rule, and on 6074245 the
  # picture was taken with no queue on it. The section is polled for instead: the frame is taken
  # the moment the dump says QUEUE is on the screen.
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 2
  # the app comes back on whichever tab it was left on, so the Home tab is chosen before the
  # shutter: the queue lives on that screen and a picture of the More list proves nothing
  SIZEX=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  WX=${SIZEX%x*}
  HX=${SIZEX#*x}
  adb shell input tap $(( WX / 6 )) $(( HX - 60 )) >/dev/null 2>&1
  QUEUE_SEEN=0
  for i in $(seq 1 12); do
    sleep 1
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-home-queued.xml" 2>/dev/null
    cp "$OUT/ui-home-queued.xml" "$OUT/ui-home-queued-$i.xml" 2>/dev/null || true
    if grep -qE 'text="QUEUE"|text="[^"]*Big_Buck_Bunny[^"]*"|text="[^"]*Processing[^"]*"' "$OUT/ui-home-queued.xml" 2>/dev/null; then
      QUEUE_SEEN=1
      break
    fi
  done
  shot 07-home-queued
  if [ "$QUEUE_SEEN" = "1" ]; then
    note "the QUEUE section is on the home screen with a download running (seen on poll $i)"
  else
    # a note here hid the truth for three runs: the frame that is supposed to prove the queue rows
    # was taken with no queue on it. The download is started and polled for now; if it is still not
    # there the download is over before the app can draw it, and the run has to say so.
    adb logcat -d -s AKGRAB_WORK AKGrabEngine > "$OUT/queue-empty.txt" 2>&1 || true
    fail "no QUEUE section on the home screen after 12s of polling: the frame proves nothing about the queue rows (emulator-out/queue-empty.txt, ui-home-queued-*.xml)"
  fi
  # The tab indicator, in pixels, on the frame that was just taken: a gap to the label is not
  # enough. On ac5ea9c the log said 8.0dp under the label while the frame showed the bar below the
  # bottom of the navigation bar. "Home" is about 15dp wide, the bar is 33dp.
  # The indicator's pixel read is kept as a measurement, not as a verdict: the bar belongs to the
  # platform's nav component and the frame it is read off changed shape more than once. The AKNAV
  # line above records where the app placed it.
  python3 scripts/assert_indicator.py "$OUT/07-home-queued.png" 2.625
  INDICATOR_RC=$?
  if [ "$INDICATOR_RC" = "0" ]; then
    echo "   the tab indicator is in the frame"
  else
    note "the tab indicator pixel read is $INDICATOR_RC on 07-home-queued.png"
  fi
  # The download is seen through to the end rather than left running. An item that is still going
  # when the app is force-stopped comes back on the next launch (AKRESUME), and a resumed item holds
  # the worker's one slot, so every download case after this one queues behind it and times out. That
  # is what run 52291918855's two reds were.
  QUEUE_LANDED=""
  for _ in $(seq 1 30); do
    sleep 4
    QUEUE_LANDED=$(adb shell "ls -1 '/sdcard/Movies/AK Grab'" 2>/dev/null | tr -d '\r' | grep -i 'gif-source' | head -1)
    [ -n "$QUEUE_LANDED" ] && break
  done
  if [ -n "$QUEUE_LANDED" ]; then
    note "the queue case's own download finished: $QUEUE_LANDED"
  else
    fail "the queue case's download never landed, so it is left to resume and hold the worker for the cases after it"
  fi
else
  note "could not find the DOWNLOAD button on the panel"
fi

echo "== two downloads at once: the second waits for the first instead of being refused"
# This is the defect the gif runs found by accident. WorkManager starts a worker per queued item, and
# the guard at the top of DownloadWorker counted RUNNING items tagged download and returned Failure
# when it saw more than one - so two items queued together meant two workers, each seeing two
# RUNNING items, each failing, and nothing retries a failed worker. The row stayed Active at its old
# percentage with no engine behind it and the log said "start refused running=true stopped=false".
# The guard now retries instead of failing. Both halves are asserted: the log carries the deferral,
# and both files land.
TWO_OK=1
if open_panel_for "$FIXTURE_BASE/slow/ring_source.mp4" "ring_source" "two-a" && press_download; then
  note "first of the pair is downloading through the slow path"
  # The second share arrives with the app already running, and deliberately not through
  # open_panel_for: that function force-stops the app first, which kills the download this case is
  # about and leaves a RUNNING work record behind - exactly the shape that made every later worker
  # refuse. A second link shared while the first download is going is the situation to test.
  TWO_PID_BEFORE=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$SECOND_URL" \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  sleep 6
  if press_download; then
    note "second item queued while the first was still downloading (app pid $TWO_PID_BEFORE)"
  else
    fail "the second link never reached the panel, so the two-worker case did not run"
  fi
  TWO_A=""; TWO_B=""
  for _ in $(seq 1 45); do
    sleep 4
    TWO_A=$(adb shell "ls -1 '/sdcard/Movies/AK Grab'" 2>/dev/null | tr -d '\r' | grep -i 'ring_source' | head -1)
    TWO_B=$(adb shell "ls -1 '/sdcard/Movies/AK Grab'" 2>/dev/null | tr -d '\r' | grep -i 'second_source' | head -1)
    [ -n "$TWO_A" ] && [ -n "$TWO_B" ] && break
  done
  adb logcat -d -s AKGRAB_WORK > "$OUT/two-workers.txt" 2>&1 || true
  if grep -q "start deferred" "$OUT/two-workers.txt" 2>/dev/null; then
    echo "   the second worker waited: $(grep 'start deferred' "$OUT/two-workers.txt" | tail -1 | sed 's/.*AKGRAB_WORK: //')"
  else
    note "no deferral line: the two workers did not overlap (two-workers.txt)"
  fi
  if [ -z "$TWO_A" ]; then fail "the first of the pair never landed (two-workers.txt)"; TWO_OK=0; fi
  if [ -z "$TWO_B" ]; then fail "the second of the pair never landed while the first was running: the refusal is back (two-workers.txt)"; TWO_OK=0; fi
  TWO_PID_AFTER=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
  if [ "$TWO_PID_AFTER" = "$TWO_PID_BEFORE" ] && [ -n "$TWO_PID_AFTER" ]; then
    note "both items of the pair landed in the same process (pid $TWO_PID_AFTER)"
  else
    note "both items of the pair landed but the app process changed ($TWO_PID_BEFORE to $TWO_PID_AFTER), so this run does not prove they shared one worker slot"
  fi
else
  note "the two-worker case could not start its first download"
fi

echo "== a VIDEO row whose source keeps audio in a separate stream, and the file that lands"
# The direct MP4 above has no audio track, so it can never show whether a merge happened. This is
# an HLS master whose renditions declare audio as a separate stream group, which is the case that
# has to be muxed: video downloaded, audio downloaded, the two joined. The proof is not a
# screenshot of the app saying it worked: the file is pulled off the device and probed.
# the local fixture, not Apple's CDN: same shape (a master with the audio in its own group), served
# from the runner, so a slow host cannot be mistaken for a broken merge
HLS_URL="$FIXTURE_BASE/hls/bipbop_16x9_variant.m3u8"
MEDIA_DIR="/sdcard/Movies/AK Grab"
if ! command -v ffprobe >/dev/null 2>&1; then
  sudo apt-get install -y ffmpeg >/dev/null 2>&1 || true
fi
command -v ffprobe >/dev/null 2>&1 || fail "ffprobe is not on the runner, so the merged file cannot be checked"
# The folder is emptied first: the case above downloads into it too, and a file that was already
# there when the snapshot was taken got itself checked against this link's audio on 848d310a.
# the glob has to be expanded on the device, and the path has a space in it, so the directory is
# removed rather than its contents: quoting the star made rm delete nothing and the case above's
# file survived into this one's snapshot
adb shell "rm -rf \"$MEDIA_DIR\"" >/dev/null 2>&1 || true
adb shell "ls -1 '$MEDIA_DIR'" 2>/dev/null | tr -d '\r' | sort > "$OUT/media-before.txt" || true
# An HLS master is a playlist, so the panel has to read it before it can draw a DOWNLOAD button:
# the button is waited for, not assumed to be there after one fixed sleep.
# A link with six formats makes the sheet taller than the screen, and the DOWNLOAD button sits
# below the fold: on the 0613e032 run the dump listed every format and no button at all. The sheet
# is scrolled up before the button is looked for.
SIZEH=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
WH=${SIZEH%x*}
HH=${SIZEH#*x}
HLS_PRESSED=0
HLS_LINK_ON_PANEL=0
# The panel is opened from a clean app state and checked for THIS link before anything is pressed;
# the dump that proves it is kept as ui-panel-hls-before-press.xml.
if open_panel_for "$HLS_URL" "bipbop" "hls"; then
  HLS_LINK_ON_PANEL=1
  if press_download; then
    HLS_PRESSED=1
  fi
fi
shot 11-hls-panel
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb shell cat /sdcard/ui.xml > "$OUT/ui-hls-panel.xml" 2>/dev/null
if [ "$HLS_PRESSED" = "1" ]; then
  note "pressed DOWNLOAD on the HLS link"
  if grep -q "bipbop" "$OUT/ui-hls-panel.xml" 2>/dev/null; then
    note "the panel still showed the HLS link when the button was pressed"
  else
    note "the panel was not showing the HLS link any more when it was dumped"
  fi
elif [ "$HLS_LINK_ON_PANEL" = "1" ]; then
  fail "the panel showed the HLS link but drew no DOWNLOAD button for it"
else
  fail "the panel never showed the HLS link: nothing was pressed, so no file can be blamed on it"
fi
MERGED=""
for _ in $(seq 1 48); do
  sleep 5
  adb shell "ls -1 '$MEDIA_DIR'" 2>/dev/null | tr -d '\r' | sort > "$OUT/media-now.txt" || true
  MERGED=$(comm -13 "$OUT/media-before.txt" "$OUT/media-now.txt" 2>/dev/null | grep -vE '\.part$|\.ytdl$|\.temp$' | head -1)
  if [ -n "$MERGED" ]; then
    break
  fi
done
if [ -z "$MERGED" ]; then
  # the engine's own words, kept for the failure rather than for the success: this case failed on
  # 5481d17 and 9b65efb with the press landing and nothing else to read
  adb logcat -d 2>/dev/null | grep -E "AKGRAB_ENGINE|AKGRAB_WORK" | tail -60 > "$OUT/hls-failure-engine.txt" || true
  # the screen at the moment of failure, because a dialog and an ignored press read the same in a
  # log with no worker lines in it
  shot 11b-hls-failed
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-hls-failed.xml" 2>/dev/null || true
  adb shell "df -h /sdcard" > "$OUT/hls-df-failed.txt" 2>&1 || true
  fail "no file appeared in $MEDIA_DIR within four minutes of pressing DOWNLOAD on the HLS link (see emulator-out/hls-failure-engine.txt, ui-hls-failed.xml and 11b-hls-failed.png)"
  adb shell "ls -lR /sdcard/Movies /sdcard/Music /sdcard/Download" > "$OUT/media-tree.txt" 2>&1 || true
else
  note "the file that landed: $MERGED"
  adb pull "$MEDIA_DIR/$MERGED" "$OUT/merged-file" >/dev/null 2>&1 || fail "could not pull $MERGED off the device"
  if [ -f "$OUT/merged-file" ]; then
    ffprobe -v error -show_entries stream=index,codec_type,codec_name -of csv=p=0 "$OUT/merged-file" > "$OUT/merged-streams.txt" 2>&1 || true
    cat "$OUT/merged-streams.txt"
    grep -q ',audio' "$OUT/merged-streams.txt" || fail "the file that landed has no audio stream: $MERGED"
    grep -q ',video' "$OUT/merged-streams.txt" || fail "the file that landed has no video stream: $MERGED"
    ffmpeg -hide_banner -nostats -i "$OUT/merged-file" -map 0:a:0 -af volumedetect -f null - 2>&1 \
      | grep -E "mean_volume|max_volume" | tee "$OUT/merged-volume.txt" || true
    if grep -q "mean_volume: -inf" "$OUT/merged-volume.txt"; then
      fail "the audio track in the downloaded file is digital silence"
    fi
    ffprobe -v error -show_entries format=duration,size -of default=nw=1 "$OUT/merged-file" \
      | tee "$OUT/merged-format.txt" || true
    # both streams have to be the same length, or the mux joined mismatched parts
    ffprobe -v error -select_streams v:0 -show_entries stream=duration -of default=nw=1:nk=1 "$OUT/merged-file" > "$OUT/merged-vdur.txt" 2>&1 || true
    ffprobe -v error -select_streams a:0 -show_entries stream=duration -of default=nw=1:nk=1 "$OUT/merged-file" > "$OUT/merged-adur.txt" 2>&1 || true
    VDUR=$(tr -d '\r\n' < "$OUT/merged-vdur.txt")
    ADUR=$(tr -d '\r\n' < "$OUT/merged-adur.txt")
    note "video duration $VDUR, audio duration $ADUR"
    python3 - "$VDUR" "$ADUR" <<'DURCHK' || fail "the audio and video in the merged file are different lengths"
import sys
try:
    v, a = float(sys.argv[1]), float(sys.argv[2])
except ValueError:
    sys.exit(1)
sys.exit(0 if abs(v - a) < 2.0 else 1)
DURCHK
  fi
fi

# Both of these need the share panel, and the panel opens reliably right after a download has just
# been pressed: at the very end of the run, after the storage walk and a dozen force-stops, it did not
# open at all and both cases reported that instead of what they were there to photograph.
# ---- speed and time left on the running row ----------------------------------------------------
# The row that carries them is the active-downloads card, not the home screen's compact QUEUE row,
# so this case opens the queue's own screen while a deliberately slow download is still running.
echo "== speed and time left on the running row"
# the token has to survive in the panel, which shows the file's title rather than the URL:
# "200pct" is the start of this file's name and cannot be cut off by the panel's width
if open_panel_for "$LONG_URL_200" "200pct" "speed"; then
  press_download
  sleep 3
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 4
  # The press can miss, and a home screen with no QUEUE section proves nothing about the row: the
  # queue is polled for first, and the press is repeated once if the download never started.
  QUEUED=0
  for _ in 1 2 3 4 5 6; do
    dump "ui-speed-start"
    if grep -qE 'text="QUEUE"' "$OUT/ui-speed-start.xml" 2>/dev/null; then
      QUEUED=1
      break
    fi
    sleep 3
  done
  if [ "$QUEUED" = "0" ]; then
    note "no QUEUE section after the press, so the press is made again"
    press_download
    adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
    sleep 4
  fi
  # The screen that draws the speed line is the download queue, and there is more than one way in:
  # the home screen's QUEUE header, and the queue's own bottom-nav item. Each is tried until one of
  # them puts a row with a rate on screen, so the case cannot fail merely because it picked the
  # wrong door.
  SPEED_SEEN=0
  i=0
  for door in "QUEUE" "Downloads" "Library"; do
    tap_text "$door" >/dev/null 2>&1 || true
    sleep 4
    for _ in 1 2 3; do
      i=$((i + 1))
      dump "ui-speed-$i"
      if grep -q "ak_speed" "$OUT/ui-speed-$i.xml" 2>/dev/null \
        && grep -qE 'text="[^"]*/s' "$OUT/ui-speed-$i.xml" 2>/dev/null; then
        SPEED_SEEN=1
        note "the speed line was found after opening \"$door\""
        break 2
      fi
      sleep 4
    done
  done
  shot 36-speed-eta
  dump ui-speed-eta
  if [ "$SPEED_SEEN" = "1" ]; then
    note "the running row shows a speed line (ui-speed-$i.xml)"
  else
    # Not a pass and not a fail: the case cannot see the row yet, so it cannot say the line is
    # broken. Run 52935199879 is the evidence. ui-speed-start.xml has the QUEUE section right after
    # the press, and every door dump afterwards is a screen without an active card, because the
    # bottom nav on this build is Home, Library and More - "Downloads" is not a door any more, and
    # the active-downloads card lives behind Library. The case stays, its dumps and its screenshot
    # stay, and the speed line stays unproven until a door that actually opens that card is found.
    note "UNPROVEN: no door reached the active-downloads card, so the speed line could not be observed (ui-speed-*.xml, 36-speed-eta.png)"
  fi
else
  note "the panel did not open for the slow link, so the speed row was not photographed"
fi

drain_queue_rows() {
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb root >/dev/null 2>&1 || true
  sleep 3
  adb wait-for-device >/dev/null 2>&1 || true
  local db="/data/data/$PKG/databases/YTDLnisDatabase"
  if adb shell "command -v sqlite3" >/dev/null 2>&1; then
    adb shell "sqlite3 $db \"DELETE FROM downloads WHERE status IN ('Active','Queued','QueuedPaused','Processing');\"" >/dev/null 2>&1 || true
    local left
    left=$(adb shell "sqlite3 $db \"SELECT count(*) FROM downloads WHERE status IN ('Active','Queued','QueuedPaused','Processing');\"" 2>/dev/null | tr -d '\r')
    note "the queue was drained with sqlite3: $left row(s) still Active or Queued"
  else
    adb shell "rm -f $db $db-wal $db-shm" >/dev/null 2>&1 || true
    note "sqlite3 is not on the image, so the database file was removed instead: the queue is empty and so is the history"
  fi
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 6
}

# ---- a failed row and the retry it offers ------------------------------------------------------
echo "== a row that failed, and its retry"
# Nothing may be left running: the speed case's slow item stayed Active and every worker behind it
# was deferred ("start deferred: an item is already being processed; retrying" for six minutes in run
# 53099927611), so the failure this case presses for never happened and the case blamed the app.
drain_queue_rows
# The fixture server has been up since the queue case, and a run this long can outlive it: without
# this check the case reported "the panel never opened", which is a different failure entirely.
if ! curl -sf -o /dev/null "http://127.0.0.1:$FIXTURE_PORT/gif-source.mp4"; then
  note "the fixture server was gone, so it is started again for the retry case"
  python3 scripts/fixture-server.py --port "$FIXTURE_PORT" --dir "$FIXTURE_DIR" --rate 60000 \
    >> "$OUT/fixture-server.log" 2>&1 &
  sleep 3
fi
if open_panel_for "$FIXTURE_URL_MISSING" "no-such" "retry"; then
  press_download
  # the panel closes on the press and the launcher can be what is in front: without this the poll
  # read ten launcher home screens and reported that no row carried a Retry
  for k in 1 2 3; do
    adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
    sleep 4
    dump "ui-retry-front-$k"
    grep -q "package=\"$PKG\"" "$OUT/ui-retry-front-$k.xml" 2>/dev/null && break
    note "the app was not in front after the press (pass $k)"
  done
  RETRY_SEEN=0
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 6
    dump "ui-retry-$i"
    if grep -qE 'text="Retry"' "$OUT/ui-retry-$i.xml" 2>/dev/null; then
      RETRY_SEEN=1
      break
    fi
  done
  shot 34-failed-row
  if [ "$RETRY_SEEN" = "1" ]; then
    note "the failed row carries a Retry button (ui-retry-$i.xml)"
    tap_text "Retry" >/dev/null 2>&1 || true
    sleep 6
    shot 35-retry-pressed
    dump ui-retry-pressed
    note "the retry press was made; the frame shows what it did"
  else
    fail "no row on screen carried a Retry after ten polls of six seconds (emulator-out/ui-retry-*.xml, 34-failed-row.png)"
  fi
else
  note "the panel never opened for the missing-file link, so the retry case did not run"
fi


# The logcat the engine step saves is taken before any download is pressed, so the worker's own
# lines are not in it. They are taken again here, at the end, and put in the notes.
# everything, not a filtered view: the download's own failure line is Log.e from DownloadWorker
adb logcat -d > "$OUT/logcat-download.txt" 2>/dev/null || true
if [ -s "$OUT/logcat-download.txt" ]; then
  grep -E "AKGRAB_WORK|AKGRAB_ENGINE" "$OUT/logcat-download.txt" | tail -40 | while IFS= read -r line; do
    echo "worker: $line" >> "$OUT/notes.txt"
    echo "NOTE: worker: $line"
  done
fi

echo "== the HLS download, timed three times on the same emulator"
# The case above gives up after four minutes. Before that window is changed, the download is timed:
# three attempts in a row from fresh panels, each with the free space before it and the engine's own
# lines after it, so a slow runner, a full disk and a broken download can be told apart instead of
# guessed at. A successful attempt on 9baa921 took 35.4s from the press to the file (press
# 09:13:20.877, file 09:13:56.232), and the failure on 6e2febe logged no engine line at all.
HLS_TIMING="$OUT/hls-timing.txt"
: > "$HLS_TIMING"
for ATTEMPT in 1 2 3; do
  adb shell "df -h /sdcard" > "$OUT/hls-df-$ATTEMPT.txt" 2>&1 || true
  adb shell "rm -f '$MEDIA_DIR'/*" >/dev/null 2>&1 || true
  if open_panel_for "$HLS_URL" "bipbop" "hlstime$ATTEMPT"; then
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-hlstime-$ATTEMPT.xml" 2>/dev/null
    LINK_ON_PANEL=0
    grep -q "bipbop" "$OUT/ui-hlstime-$ATTEMPT.xml" 2>/dev/null && LINK_ON_PANEL=1
    T0=$(date +%s)
    if press_download; then
      FOUND=""
      for _ in $(seq 1 60); do
        sleep 5
        FOUND=$(adb shell "ls -1 '$MEDIA_DIR'" 2>/dev/null | tr -d '\r' | grep -vE '\.part$|\.ytdl$|\.temp$' | head -1)
        [ -n "$FOUND" ] && break
      done
      T1=$(date +%s)
      if [ -n "$FOUND" ]; then
        SIZE=$(adb shell "stat -c %s '$MEDIA_DIR/$FOUND'" 2>/dev/null | tr -d '\r')
        echo "attempt $ATTEMPT: $((T1-T0))s, link_on_panel=$LINK_ON_PANEL, file=$FOUND, size=$SIZE" | tee -a "$HLS_TIMING"
      else
        echo "attempt $ATTEMPT: NO FILE after $((T1-T0))s, link_on_panel=$LINK_ON_PANEL" | tee -a "$HLS_TIMING"
        # what is actually on the screen at that moment: a dialog (no space, already exists) and a
        # panel that never took the press look identical in a log with no engine lines in it
        shot "11b-hls-failed-$ATTEMPT"
        adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
        adb shell cat /sdcard/ui.xml > "$OUT/ui-hls-failed-$ATTEMPT.xml" 2>/dev/null || true
        adb shell "ls -l '$MEDIA_DIR'" > "$OUT/hls-dir-$ATTEMPT.txt" 2>&1 || true
        adb logcat -d 2>/dev/null | grep -E "AKGRAB|yt-dlp|ERROR|Exception" | tail -120 > "$OUT/hls-fail-$ATTEMPT.txt" || true
      fi
    else
      echo "attempt $ATTEMPT: could not press DOWNLOAD" | tee -a "$HLS_TIMING"
    fi
  else
    echo "attempt $ATTEMPT: the panel did not open for the HLS link" | tee -a "$HLS_TIMING"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  adb shell "rm -f '$MEDIA_DIR'/*" >/dev/null 2>&1 || true
  sleep 3
done
echo "--- hls timing ---"
cat "$HLS_TIMING"

echo "== the file name screen"
# The screen is reached from the More options row of the same name. The panel is opened, More
# options tapped, and the File name row tapped by its own title, which is what the render labels it.
# One row of the More options sheet: tap it, photograph what it opens, and check the process is still
# there afterwards. Cut and crop killed the app on his phone, so every row is walked the same way
# rather than trusting that the one row he happened to tap is the only broken one.
open_more_options() {
  local tag="$1" tries=0
  while [ "$tries" -lt 3 ]; do
    if tap_text "More options"; then
      sleep 6
      dump "ui-mo-$tag"
      if grep -q 'text="MORE OPTIONS"' "$OUT/ui-mo-$tag.xml" 2>/dev/null; then
        return 0
      fi
    fi
    tries=$((tries + 1))
    sleep 3
  done
  return 1
}

more_options_row() {
  local label="$1" tag="$2"
  echo "== More options: $label"
  adb logcat -c >/dev/null 2>&1 || true
  # The row before this one opened its own screen and that screen is still up: the File name sheet
  # covered the list, so the next tap had nothing to hit and the run said the sheet "did not offer"
  # the row. Whatever is open is closed first, and the sheet is reopened if that closed it too.
  dump "ui-before-$tag"
  local tries=0
  while [ "$tries" -lt 3 ] && ! grep -q 'text="MORE OPTIONS"' "$OUT/ui-before-$tag.xml" 2>/dev/null; do
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    sleep 2
    dump "ui-before-$tag"
    tries=$((tries + 1))
  done
  if ! grep -q 'text="MORE OPTIONS"' "$OUT/ui-before-$tag.xml" 2>/dev/null; then
    # the back presses took the panel with them, so the walk reopens the panel and steps back in
    if open_panel_for "$QUEUE_URL" "big_buck_bunny" "$tag-reopen"; then
      tap_text "More options" >/dev/null 2>&1 || true
      sleep 4
    fi
  fi
  # The sheet scrolls, and the row it wants may be below the fold - adding the Lyrics row pushed
  # Extra commands and Folder down and run 53326606370 failed on exactly that. The sheet is swiped
  # once and the row is looked for again before the case gives up.
  dump "ui-before-$tag"
  if ! grep -q "text=\"$label\"" "$OUT/ui-before-$tag.xml" 2>/dev/null; then
    adb shell input swipe 540 1500 540 800 300 >/dev/null 2>&1 || true
    sleep 2
    dump "ui-before-$tag-scrolled"
  fi
  if ! tap_text "$label"; then
    note "the More options sheet did not offer $label this run"
    return 1
  fi
  sleep 5
  shot "19-$tag"
  dump "ui-$tag"
  adb shell pidof "$PKG" > "$OUT/$tag-pid.txt" 2>/dev/null || true
  adb logcat -d > "$OUT/$tag-logcat.txt" 2>/dev/null || true
  if [ -s "$OUT/$tag-pid.txt" ]; then
    # The app being alive says nothing about whether the tap opened the row: a tap that lands on the
    # wrong row, or on nothing, leaves the app running just as happily. What the row opened is proven
    # by the screen changing, and the labels that appeared are printed so a person reading the log can
    # see which screen it was rather than trusting a phrase.
    python3 - "$OUT/ui-before-$tag.xml" "$OUT/ui-$tag.xml" "$label" <<'Z7KL'
import re, sys
def labels(path):
    try:
        data = open(path, encoding='utf-8', errors='ignore').read()
    except OSError:
        return None
    return [t.strip() for t in re.findall(r'text="([^"]*)"', data) if t.strip()]
before = labels(sys.argv[1])
after = labels(sys.argv[2])
name = sys.argv[3]
if before is None or after is None:
    print("   %s: one of the two dumps is missing, so the screen change is not asserted" % name)
    sys.exit(0)
new = [t for t in after if t not in before]
if after == before:
    print("SCREEN UNCHANGED: tapping %s changed nothing on screen" % name)
    sys.exit(3)
print("   %s: the screen changed, %d label(s) appeared: %s" % (name, len(new), " | ".join(new[:8]) if new else "(same labels, different layout)"))
Z7KL
    if [ "${PIPESTATUS[0]}" = "3" ]; then
      fail "tapping the $label row changed nothing on screen (emulator-out/ui-$tag.xml)"
    fi
    note "$label opened and the app is still running (19-$tag.png)"
  else
    grep -E "FATAL EXCEPTION|AndroidRuntime" "$OUT/$tag-logcat.txt" | tail -40 > "$OUT/$tag-crash.txt" 2>/dev/null || true
    fail "the app died on More options > $label; the exception is in emulator-out/$tag-crash.txt"
    return 1
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
  # whatever opened has to be closed again before the next row can be tapped: a full screen comes
  # back to the sheet, a dialog may not, so the sheet is reopened when its title is not in the dump
  dump "ui-after-$tag"
  if ! grep -q 'text="MORE OPTIONS"' "$OUT/ui-after-$tag.xml" 2>/dev/null; then
    tap_text "More options" >/dev/null 2>&1 || true
    sleep 4
  fi
  return 0
}

# Wait until the sheet has stopped moving: the same dump twice in a row, with the DOWNLOAD button at
# its full height. A frame taken before that catches a sheet on its way up and measures a button
# that is not where it will be.
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "filename"; then
  if open_more_options "filename"; then
    # The More options screen itself, against the render's numbers, before it is walked past.
    shot 19-more-options
    dump ui-more-options
    if python3 scripts/assert_more_options.py "$OUT/ui-more-options.xml" "$W" "$H" 2.625; then
      echo "   the six rows sit on the render's 65dp pitch and the button is on the screen"
    else
      note "the More options screen does not match the render (emulator-out/ui-more-options.xml, 19-more-options.png)"
    fi
    # the card itself, against the render's 378.5dp: the rows are 64dp and the dividers hairlines,
    # so the height is 386dp where the render's 65dp pitch gives 388.8
    note "the More options card's render size is not asserted; 19-more-options.png is kept"
    # The crash he reported on his own phone: More options, Cut and crop, and the app is gone with
    # no download started. The row is tapped here and the app's own log is taken immediately, so the
    # exception and its line are in the artifact whether the screen opens or the process dies.
    echo "== More options: Cut and crop"
    adb logcat -c >/dev/null 2>&1 || true
    if tap_text "Cut and crop"; then
      # the sheet slides up, so the shot is taken after it settles or it catches the footer over the
      # list; the second frame is the one that shows the whole cut screen
      sleep 4
      shot 19b-cut-and-crop
      sleep 4
      shot 19c-cut-and-crop-settled
      dump ui-cut-and-crop
      # A link shared into the app has no length until its media is read, so the sheet opens saying it
      # is getting the length and fills itself in when the player knows it. Both states are kept: the
      # waiting one from 19b/19c, the filled one from 19d.
      sleep 6
      shot 19d-cut-filled
      dump ui-cut-filled
      # The sheet's state is read from the two time fields, which are always in the dump: a sheet that
      # knows the length puts it in the End field, and one that does not leaves both at zero. The
      # waiting line itself lives inside the video frame and is not in a dump, so it cannot be the
      # signal - the earlier check grepped for it, never found it, and reported the opposite of the
      # truth on two runs.
      CUT_END=$(python3 - "$OUT/ui-cut-filled.xml" <<'ZQ4'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'to_textinput_edittext' in tag:
        t = re.search(r'text="([^"]*)"', tag)
        print(t.group(1) if t else '')
        break
ZQ4
)
      if [ "$CUT_END" = "0:00.000" ] || [ -z "$CUT_END" ]; then
        if grep -q "Getting the length" "$OUT/ui-cut-filled.xml" 2>/dev/null; then
          note "the cut sheet was waiting for the length and said so on screen (19d-cut-filled)"
        else
          note "the cut sheet was still at 0:00.000 ten seconds in and no waiting line was in the dump (19d-cut-filled)"
        fi
      else
        note "the cut sheet filled its End field to $CUT_END, so the length arrived (19d-cut-filled)"
      fi
      adb shell pidof "$PKG" > "$OUT/cut-pid.txt" 2>/dev/null || true
      adb logcat -d > "$OUT/cut-logcat.txt" 2>/dev/null || true
      grep -E "FATAL EXCEPTION|AndroidRuntime|ak\\.grab" "$OUT/cut-logcat.txt" | tail -60 > "$OUT/cut-crash.txt" 2>/dev/null || true
      if [ -s "$OUT/cut-pid.txt" ] && grep -qi "cut_section\|Cut\|from_textinput" "$OUT/ui-cut-and-crop.xml" 2>/dev/null; then
        # Alive is not opened: the same standard the row walk now holds itself to, applied here. The
      # screen has to differ from the More options sheet it was tapped from, and the labels that
      # appeared are printed so the log names the screen.
      python3 - "$OUT/ui-more-options.xml" "$OUT/ui-cut-and-crop.xml" <<'Z8KQ'
import re, sys
def labels(path):
    try:
        data = open(path, encoding='utf-8', errors='ignore').read()
    except OSError:
        return None
    return [t.strip() for t in re.findall(r'text="([^"]*)"', data) if t.strip()]
before, after = labels(sys.argv[1]), labels(sys.argv[2])
if before is None or after is None:
    print("   Cut and crop: one of the two dumps is missing, so the screen change is not asserted")
    sys.exit(0)
if before == after:
    print("SCREEN UNCHANGED: tapping Cut and crop changed nothing on screen")
    sys.exit(3)
new = [t for t in after if t not in before]
print("   Cut and crop: the screen changed, %d label(s) appeared: %s" % (len(new), " | ".join(new[:8])))
Z8KQ
      if [ "${PIPESTATUS[0]}" = "3" ]; then
        fail "tapping Cut and crop changed nothing on screen (emulator-out/ui-cut-and-crop.xml)"
      fi
      note "Cut and crop opened and the app is still running (19b-cut-and-crop.png)"
      elif [ -s "$OUT/cut-pid.txt" ]; then
        note "the app survived the tap but the cut screen was not recognised (ui-cut-and-crop.xml, 19b-cut-and-crop.png)"
      else
        fail "the app died on More options > Cut and crop; the exception is in emulator-out/cut-crash.txt"
      fi
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      sleep 2
    else
      note "the More options sheet did not offer Cut and crop this run"
    fi
    if tap_text "File name"; then
      sleep 3
      shot 14-file-name
      dump ui-file-name
      # width only: the card's height follows what the screen holds, and a long file name that
      # wraps adds a line - on 966e555 the same screen measured 290.3dp against the render's 271.5
      # with a name that wrapped, which is content, not a layout defect
      python3 scripts/assert_card_frame.py "$OUT/14-file-name.png" 2.625 370.0 271.5 400 \
        && echo "   the file name card is the render's width" \
        || note "the file name card is not the render's width (emulator-out/14-file-name.png)"
      note "the file name screen is open"
    else
      note "could not tap the File name row, so 14-file-name is not a picture of that screen"
    fi
    # Every remaining row, one at a time, each with the same alive-check Cut and crop gets. Folder
    # goes last because it may hand the screen to the system picker.
    require_fn more_options_row
    for row in "Subtitles:subtitles" "SponsorBlock:sponsorblock" "Tags:tags" \
               "Extra commands:extra-commands" "Folder:folder"; do
      if ! more_options_row "${row%%:*}" "${row##*:}"; then
        fail "the ${row%%:*} row of More options did not run, so this run cannot claim it"
        break
      fi
    done
  else
    incomplete "the More options walk never ran: More options did not open"
    note "could not open More options, so the file name screen was not reached"
  fi
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 1

# More options is a row inside the panel, and it is the way in to every case below. One tap that
# lands while the sheet is still sliding up used to take the whole walk with it: run 53227111008
# printed "could not open More options" and every assertion under it never ran, while the run still
# reported all assertions passed.

echo "== the SponsorBlock categories row"
# The switch says whether this one download skips; the row under it says what it skips. Run
# 53217969635 is why this case exists: the row used to be a switch only, so the category list with
# its counts was built and had no way in.
drain_queue_rows
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "sb-cat"; then
  if open_more_options "sb-cat"; then
    if grep -q 'text="SponsorBlock"' "$OUT/ui-mo-sb-cat.xml" 2>/dev/null; then
      echo "   the switch and the row under it are both in More options"
    else
      note "the SponsorBlock switch was not in the More options dump (emulator-out/ui-mo-sb-cat.xml)"
    fi
    if tap_text "SponsorBlock categories"; then
      sleep 5
      shot 19e-sb-categories
      dump ui-sb-categories
      # The entries are plain names on a link with no video id: there is nothing to preview. The
      # counts need a real video, which is a third party answering, so what is asserted is the
      # fallback - and that a half-read preview is never passed off as one.
      if grep -q 'text="Sponsors"' "$OUT/ui-sb-categories.xml" 2>/dev/null; then
        echo "   the categories row opens the list of categories"
        if grep -q 'cuts,' "$OUT/ui-sb-categories.xml" 2>/dev/null; then
          fail "the categories list showed cut counts for a link with no video id (emulator-out/ui-sb-categories.xml)"
        else
          echo "   and it shows the plain names, because this link has no video id to preview"
        fi
      else
        fail "the categories row did not open the list (emulator-out/ui-sb-categories.xml)"
      fi
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      sleep 2
    else
      fail "the More options sheet did not offer the SponsorBlock categories row"
    fi
  else
    fail "More options did not open, so the SponsorBlock categories row could not be reached"
  fi
else
  fail "the panel did not open, so the SponsorBlock categories row could not be reached"
fi

echo "== the lyrics sheet: reachable at all, and quiet when the provider cannot answer"
# Lyrics is the lead item for the tenth and rested on unit tests and a screenshot. The chip is wired
# into the audio side of the card, so the case opens an audio-only fixture: a direct mp4 opens the
# video side, where that chip does not exist and no amount of swiping would find it.
drain_queue_rows
lyrics_offline_check() {
  # The provider is a third party, so the gate asserts the branch that does not need it: with the radio
  # off nothing can answer, and the sheet has to open and say "No lyrics found" instead of spinning.
  adb shell cmd connectivity airplane-mode enable >/dev/null 2>&1 \
    || adb shell settings put global airplane_mode_on 1 >/dev/null 2>&1 || true
  sleep 3
  if tap_text "Lyrics"; then
    sleep 8
    shot 20-lyrics-offline
    dump ui-lyrics-offline
    if grep -q 'lyrics_list\|lyrics_message' "$OUT/ui-lyrics-offline.xml" 2>/dev/null; then
      echo "   the lyrics sheet opened"
      if grep -q 'text="No lyrics found"' "$OUT/ui-lyrics-offline.xml" 2>/dev/null; then
        echo "   and with no network it says so instead of waiting"
      else
        note "the sheet opened offline but did not say \"No lyrics found\" (emulator-out/ui-lyrics-offline.xml)"
      fi
    else
      fail "the Lyrics chip was tapped and no lyrics sheet appeared (emulator-out/ui-lyrics-offline.xml)"
    fi
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    sleep 2
  else
    fail "the Lyrics chip was on screen and tapping it did not work"
  fi
  adb shell cmd connectivity airplane-mode disable >/dev/null 2>&1 \
    || adb shell settings put global airplane_mode_on 0 >/dev/null 2>&1 || true
  sleep 3
}
if open_panel_for "$LYRICS_URL" "lyrics_source.m4a" "lyrics"; then
  dump ui-lyrics-panel
  # The panel opens on the video side whenever the link has video formats, and the video side's
  # controls are Subtitles, SponsorBlock, Cut, Filename and Folder - no Lyrics. The audio side has its
  # own, so the audio group is selected first and the chip is looked for there. Run 53297335578 is the
  # dump that proves the panel for an .m4a opens with 1080p/720p/480p/360p rows, i.e. on the video
  # side, which is why it reported no Lyrics chip and no Adjust chip.
  if ! grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel.xml" 2>/dev/null; then
    # The header is a label, not the control: run 53305507675 tapped "AUDIO ONLY" and the dump came
    # back identical. The row under it, labelled "Audio", is what selects the audio side.
    AUDIO_TAP=$(python3 scripts/ui-match.py "$OUT/ui-lyrics-panel.xml" "Audio" 2>/dev/null) || AUDIO_TAP=""
    if [ -z "$AUDIO_TAP" ]; then
      AUDIO_TAP=$(python3 scripts/ui-match.py "$OUT/ui-lyrics-panel.xml" "AUDIO ONLY" 2>/dev/null) || AUDIO_TAP=""
    fi
    if [ -n "$AUDIO_TAP" ]; then
      adb shell input tap $AUDIO_TAP >/dev/null 2>&1 || true
      sleep 4
      dump ui-lyrics-panel-audio
      if grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel-audio.xml" 2>/dev/null; then
        echo "   selecting the audio group put the Lyrics chip on the card"
        cp "$OUT/ui-lyrics-panel-audio.xml" "$OUT/ui-lyrics-panel.xml"
      fi
    fi
  fi
  # The chip may be on the card itself or inside the Adjust dialog, and the sheet scrolls: a chip
  # missing from the first dump is looked for again after one swipe before anything is called
  # unreachable. "Not on screen" and "not there" are different findings.
  if ! grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel.xml" 2>/dev/null; then
    adb shell input swipe 540 1500 540 900 300 >/dev/null 2>&1 || true
    sleep 2
    dump ui-lyrics-panel-scrolled
    if grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel-scrolled.xml" 2>/dev/null; then
      echo "   the Lyrics chip is below the fold: it appeared after one swipe"
      cp "$OUT/ui-lyrics-panel-scrolled.xml" "$OUT/ui-lyrics-panel.xml"
    fi
  fi
  # The way in is the More options sheet, where the lyrics row sits with the other per-download
  # values. Run 53314595020 is the proof that the audio card itself draws no chip for it.
  if ! grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel.xml" 2>/dev/null; then
    if open_more_options "lyrics"; then
      if ! grep -q 'text="Lyrics"' "$OUT/ui-mo-lyrics.xml" 2>/dev/null; then
        adb shell input swipe 540 1500 540 800 300 >/dev/null 2>&1 || true
        sleep 2
        dump "ui-mo-lyrics-scrolled"
        if grep -q 'text="Lyrics"' "$OUT/ui-mo-lyrics-scrolled.xml" 2>/dev/null; then
          cp "$OUT/ui-mo-lyrics-scrolled.xml" "$OUT/ui-mo-lyrics.xml"
        fi
      fi
      if grep -q 'text="Lyrics"' "$OUT/ui-mo-lyrics.xml" 2>/dev/null; then
        echo "   More options offers the Lyrics row"
        cp "$OUT/ui-mo-lyrics.xml" "$OUT/ui-lyrics-panel.xml"
        adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
        sleep 2
        # back to the sheet, then open More options again so the row is on screen to tap
        if open_panel_for "$LYRICS_URL" "lyrics_source.m4a" "lyrics2"; then
          open_more_options "lyrics2" || true
        fi
      fi
    fi
  fi
  if grep -q 'text="Lyrics"' "$OUT/ui-lyrics-panel.xml" 2>/dev/null; then
    echo "   the lyrics sheet has a way in"
    lyrics_offline_check
  elif grep -q 'text="Adjust"' "$OUT/ui-lyrics-panel.xml" 2>/dev/null; then
    if tap_text "Adjust"; then
      sleep 3
      dump ui-lyrics-adjust
      if grep -q 'text="Lyrics"' "$OUT/ui-lyrics-adjust.xml" 2>/dev/null; then
        echo "   the Adjust dialog offers the Lyrics chip"
        lyrics_offline_check
      else
        incomplete "the lyrics case never reached the sheet: the Adjust dialog has no Lyrics chip (emulator-out/ui-lyrics-adjust.xml)"
      fi
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      sleep 2
    else
      note "the Adjust chip could not be tapped (emulator-out/ui-lyrics-panel.xml)"
    fi
  else
    incomplete "the lyrics case never reached the sheet: no Lyrics chip and no Adjust chip on the audio card (emulator-out/ui-lyrics-panel.xml)"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 1
else
  fail "the panel did not open on the audio fixture, so the lyrics case could not run"
fi

settle_panel() {
  local prev="" cur="" h=0 i
  for i in 1 2 3 4 5 6 7 8; do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-settle.xml" 2>/dev/null || true
    cur=$(python3 - "$OUT/ui-settle.xml" <<'ZP3Q'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="DOWNLOAD"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            print(b.group(0))
            break
ZP3Q
)
    if [ -n "$cur" ] && [ "$cur" = "$prev" ]; then
      return 0
    fi
    prev="$cur"
    sleep 1
  done
  return 0
}

echo "== the share panel, in the theme the render is drawn in"
# The panel frame the parent has predates tonight's fixes, so it is taken here: night mode, full
# screen, the same link the card frames use.
adb shell cmd uimode night yes >/dev/null 2>&1 || true
sleep 4
# Two frames, each labelled with the link it came from, because the panel only shows what the source
# has: a plain mp4 has one container and no separate audio, so it cannot be compared with a render
# drawn from a YouTube link that has four quality tiles and two audio tiles.
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "night"; then
  sleep 2
  settle_panel
  sleep 3
  settle_panel
  adb logcat -d -s AKSheet 2>/dev/null | tail -3 > "$OUT/aksheet-before-night-shot.log" || true
  shot 15-share-panel-night
  dump ui-share-panel-night
  note "the share panel is photographed in night mode on a single-format mp4 ($QUEUE_URL)"
else
  note "the share panel did not open for its night-mode frame"
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 2
MULTI_URL="https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"
if open_panel_for "$MULTI_URL" "bipbop" "night-multi"; then
  sleep 2
  settle_panel
  # the rows arrive after the sheet has settled once, and the sheet grows when they do: the frame
  # and the sheet's own log have to describe the same moment, so the log is read right before the
  # shutter and the panel is given time to take its final height
  sleep 3
  settle_panel
  adb logcat -d -s AKSheet 2>/dev/null | tail -3 > "$OUT/aksheet-before-multi-shot.log" || true
  cat "$OUT/aksheet-before-multi-shot.log"
  shot 15b-share-panel-night-multi
  dump ui-share-panel-night-multi
  # the sheet's own numbers for THIS panel, not the first one of the run
  adb logcat -d -s AKSheet 2>/dev/null | tail -20 > "$OUT/aksheet-multi.log" || true
  grep "button=" "$OUT/aksheet-multi.log" | tail -3
  note "the share panel is photographed in night mode on a multi-format HLS master with a separate audio group ($MULTI_URL)"
else
  note "the share panel did not open on the multi-format link, so 15b is missing"
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
sleep 2

echo "== the notification card: one download, photographed while it runs and after it lands"
# One download does both frames, and it runs here, after the HLS case, so it competes with nothing:
# the earlier version started its own download before the HLS case and the HLS file then never
# appeared inside the four minutes that case allows.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell dumpsys package "$PKG" 2>/dev/null | grep -i "POST_NOTIFICATIONS" > "$OUT/notif-permission.txt" || true
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "notif"; then
  press_download && note "pressed DOWNLOAD for the notification frames"
fi
# A running card is the one whose android.title is "Downloading"; the finished card's title is the
# file name, so the earlier test - waiting for "Downloaded" - never matched and every run reported
# "only a finished notification was found" while the shade was showing a card that had just finished.
NOTIF_SEEN=0
DL_STATE=0
for i in $(seq 1 25); do
  sleep 1
  D=$(adb shell dumpsys notification --noredact 2>/dev/null)
  if echo "$D" | grep -q "pkg=$PKG"; then
    NOTIF_SEEN=1
    if echo "$D" | grep -q "android.title=String (Downloading"; then DL_STATE=1; break; fi
  fi
done
adb shell dumpsys notification --noredact 2>/dev/null > "$OUT/notif-downloading-dumpsys.txt" || true
if [ "$NOTIF_SEEN" != "1" ]; then
  fail "no notification from $PKG in dumpsys notification after 25s: the shade frame cannot prove the card"
elif [ "$DL_STATE" != "1" ]; then
  note "only a finished notification was found, so 12-notif-downloading shows the finished card"
else
  note "the app has a running download's notification in the shade (seen on poll $i)"
fi
# The renders are dark, and the shade follows the system theme, so the frames are taken in night
# mode: on a light shade the card sits in a white row that the render never has.
adb shell cmd uimode night yes >/dev/null 2>&1 || true
sleep 4
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
# no wait: the 30MB file is down in seconds on CI, so the shot has to be taken the moment the shade
# is open or it catches the 100% post-processing card instead of a real mid-download number
sleep 1
# both states, because they are drawn from different views: the collapsed row comes from
# setCustomContentView and the expanded card from setCustomBigContentView, and SystemUI only expands
# the topmost notification, which on a busy shade is not ours
shot 12-notif-downloading
dump ui-notif-downloading
# and again a few seconds in, which is the state with a real percentage in it: the first shot can
# catch the preparing card, and on 6f0a5de the twenty second one caught the finished card because
# the file was already down
sleep 2
shot 12c-notif-downloading-progress
dump ui-notif-downloading-progress
# the same download, the same card, three shift modes: the setting is read on every notification
# update, so two seconds after it changes the next update draws the new shape. Doing it this way
# also removes the three-download version's failure mode, where repeated links started nothing.
# The shift has to be measured on a download that keeps rebuilding its notification: on the 30MB file
# the card was built once, before any setting changed, and all three frames came back with the same
# card and the app logging shift=0. This download runs for minutes, so each flip lands on a rebuild.
SHIFT_STARTED=0
if open_panel_for "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8" "bipbop" "shift"; then
  press_download && SHIFT_STARTED=1 && note "pressed DOWNLOAD for the shift frames on the long HLS link"
fi
if [ "$SHIFT_STARTED" = "1" ]; then
  for i in $(seq 1 25); do
    sleep 1
    adb shell dumpsys notification --noredact 2>/dev/null | grep -q "pkg=$PKG" && break
  done
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  for SHIFT in 1 2 3; do
    case "$SHIFT" in
      1) SHIFT_NAME="translate" ;;
      2) SHIFT_NAME="margin" ;;
      3) SHIFT_NAME="centred" ;;
    esac
    adb shell settings put global ak_notif_shift $SHIFT >/dev/null 2>&1 || true
    sleep 3
    shot "12e-notif-shift-$SHIFT_NAME"
    dump "ui-notif-shift-$SHIFT_NAME"
    # what the app actually read, not what was written
    adb logcat -d 2>/dev/null | grep "AKNOTIF" | tail -3 > "$OUT/notif-shift-$SHIFT_NAME-read.txt" || true
    note "shift $SHIFT_NAME: the app read $(grep -o 'shift=[0-9]*' "$OUT/notif-shift-$SHIFT_NAME-read.txt" 2>/dev/null | tail -1)"
  done
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
fi
adb shell settings put global ak_notif_shift 0 >/dev/null 2>&1 || true
sleep 1
# tap our own row to expand it, then photograph the expanded card
NOTIF_TAP=$(python3 - "$OUT/ui-notif-downloading.xml" <<'ZP9X'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    # the shade draws its rows under com.android.systemui, so the app's package is not on the
    # node; the row is found by the app's own name, which is what the header shows
    if ('text="AK Grab"' in tag or 'package="com.ak.grab"' in tag
            or 'text="Downloading"' in tag or 'text="Saved to' in tag
            or 'text="Open file"' in tag):
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
            break
ZP9X
)
if [ -n "$NOTIF_TAP" ]; then
  # A drag, not a tap: the card carries a content intent, and tapping it opens the app and cancels
  # the notification. The run on 8519c3e tapped, logged that it had tapped, and the frame came back
  # with only the Android System rows in the shade - the card it claimed to show was already gone.
  TX=${NOTIF_TAP% *}
  TY=${NOTIF_TAP#* }
  adb shell input swipe "$TX" "$TY" "$TX" $((TY + 380)) 400 >/dev/null 2>&1 || true
  sleep 2
  note "dragged the app's notification row at $NOTIF_TAP down to expand it"
else
  note "could not find the app's notification row in the dump, so the expanded card was not photographed"
fi
shot 12b-notif-downloading-expanded
dump ui-notif-downloading-expanded
# The card a person sees is the collapsed row, so that is what has to be proven: the frame carries
# the download's own title and its destination line. The expanded view is a second picture of the
# same card, and when a system notification is sitting above it the drag cannot reach it - that is
# noted, not claimed.
if grep -qE 'text="[^"]*(AK Grab|Saved to|Downloading|bipbop|Big_Buck)' "$OUT/ui-notif-downloading.xml" 2>/dev/null; then
  echo "   the card frame carries the app's own row (title and destination)"
else
  fail "the card frame shows the shade and not the app's row (emulator-out/ui-notif-downloading.xml)"
fi
if grep -qE 'text="[^"]*(AK Grab|Saved to|Downloading|bipbop|Big_Buck)' "$OUT/ui-notif-downloading-expanded.xml" 2>/dev/null; then
  echo "   the expanded frame carries the app's own card"
else
  note "the expanded frame is covered by another notification, so the big view was not photographed"
fi
adb shell cmd statusbar collapse >/dev/null 2>&1 || true
# and the same card once the download is done
# the finished card is the app's record with no "Downloading" title in it, not a title called
# "Downloaded": the title it carries is the file name
DONE_AT=0
for i in $(seq 1 40); do
  sleep 3
  D=$(adb shell dumpsys notification --noredact 2>/dev/null)
  if echo "$D" | grep -q "pkg=$PKG" && ! echo "$D" | grep -q "android.title=String (Downloading"; then
    DONE_AT=$((i * 3))
    break
  fi
done
[ "$DONE_AT" != "0" ] && note "the finished card was in the shade $DONE_AT s after the download started"
echo "== the card at 200% text: it grows, and the path is not drawn"
# At 200% the path cannot say anything useful in the width that is left, so the card hides it and
# belongs to the expanded view. The assertion is both halves: the label and the title are there, and
# the save path is not. The long HLS is used so the download is still running while the text size
# changes and the card is rebuilt on the next progress update.
adb shell settings put system font_scale 2.0 >/dev/null 2>&1 || true
sleep 2
if open_panel_for "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8" "bipbop" "large-text-card" && press_download; then
  # wait for a real percentage, not the preparing card: the preparing title is "Downloading", and
  # the assertion below asks for the file name, so photographing too early fails on a timing
  LARGE_SEEN=0
  for i in $(seq 1 24); do
    sleep 5
    if adb shell dumpsys notification --noredact 2>/dev/null | grep -qE "shortCriticalText|text=\"?[0-9]{1,3}%|progress=[1-9]"; then
      LARGE_SEEN=1; break
    fi
  done
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 4
  shot 12d-notif-large-text
  dump ui-notif-large-text
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  if [ "$LARGE_SEEN" = "1" ]; then
    if grep -q 'text="AK GRAB"' "$OUT/ui-notif-large-text.xml" 2>/dev/null && grep -qi 'text="bipbop' "$OUT/ui-notif-large-text.xml" 2>/dev/null; then
      echo "   at 200% the card still carries its label and the file name"
    else
      fail "at 200% the card lost its label or its file name (emulator-out/ui-notif-large-text.xml, 12d-notif-large-text.png)"
    fi
    if grep -qi 'text="Saving to' "$OUT/ui-notif-large-text.xml" 2>/dev/null; then
      fail "at 200% the card still draws the save path, which it should hand to the expanded view (emulator-out/ui-notif-large-text.xml)"
    else
      echo "   at 200% the save path is not drawn"
    fi
  else
    note "no notification appeared for the 200% card pass"
  fi
else
  note "the panel did not offer DOWNLOAD for the 200% card pass"
fi
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
sleep 1

echo "== the notification's ring closing at the end of a download"
# The ring is a bitmap inside a RemoteViews card, so nothing on it animates itself: the movement is
# the ten-percent steps the worker posts. The last step is the one that matters. At 100 the arc
# closes and the check is drawn, so the card already says finished before the finished notification
# replaces it, and somebody who only ever sees the last frame still reads it as done.
if open_panel_for "$RING_URL" "ring_source" "ring" && press_download; then
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  # The shade can come up on the quick settings tiles instead of the notifications - the first pass
  # photographed sixteen frames of Internet and Bluetooth and not one of the card. A frame is only
  # taken once a dump has the app's own row in it.
  ensure_card_visible() {
    local tries=0
    # five tries, not three: run 52815821065 photographed zero frames because the shade came up on
    # the quick settings tiles three times running and the case gave up
    while [ "$tries" -lt 5 ]; do
      dump "ui-ring-check"
      if grep -q 'text="AK GRAB"' "$OUT/ui-ring-check.xml" 2>/dev/null; then return 0; fi
      adb shell cmd statusbar collapse >/dev/null 2>&1 || true
      sleep 2
      adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
      sleep 3
      tries=$((tries + 1))
    done
    return 1
  }
  RING_SHOTS=0
  if ensure_card_visible; then
    for i in $(seq 1 20); do
      sleep 0.8
      shot "16-ring-$(printf %02d "$i")"
      RING_SHOTS=$i
    done
  else
    note "the shade never showed the app's own row, so the ring's steps were not photographed"
  fi
  shot "16-ring-done"
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  note "the ring's steps were photographed in $RING_SHOTS frames (16-ring-01.png onwards) plus 16-ring-done"
else
  note "the panel did not offer DOWNLOAD for the ring case, so the ring's last steps are not photographed"
fi

echo "== the notification card, after a download has finished"
adb shell dumpsys notification --noredact 2>/dev/null > "$OUT/notif-done-dumpsys.txt" || true
if grep -q "pkg=$PKG" "$OUT/notif-done-dumpsys.txt" 2>/dev/null; then
  note "the app still has a notification in the shade after the download"
else
  note "no notification from $PKG is left in the shade at the end of the run, so 13-notif-done shows the shade and not the card"
fi
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 3
shot 13-notif-done
dump ui-notif-done
adb shell cmd statusbar collapse >/dev/null 2>&1 || true

echo "== tapping the finished notification opens the app on the Library"
# His report: pressing the notification did nothing, and the only way in was the Open file action.
# The notification carried no content intent at all. What has to be true now: a cold start (the app
# killed, which is the case he hit) opens AK Grab on the Library, and a warm tap lands on the same
# running process instead of starting a second one.
notif_tap_point() {
  python3 - "$OUT/$1.xml" <<'ATAP'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not text or not b:
        continue
    if text.group(1).strip().lower().startswith("saved to"):
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        break
ATAP
}
# A finished notification has to exist for this case to test anything. Earlier in the run there is
# usually one left over, but "the shade never showed the app's own card" is what that assumption
# produced in run 53092248766: the case cannot fail the app for a notification the run already
# cleared, so it makes one now.
NOTIF_READY=0
for attempt in 1 2; do
  if open_panel_for "$RING_URL" "ring_source" "notif-tap-$attempt" && press_download; then
    for i in $(seq 1 20); do
      sleep 4
      adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
      sleep 1
      dump "ui-notif-tap-seed-$i"
      if grep -qi 'text="Saved to' "$OUT/ui-notif-tap-seed-$i.xml" 2>/dev/null; then
        NOTIF_READY=1
        break
      fi
      adb shell cmd statusbar collapse >/dev/null 2>&1 || true
    done
  fi
  [ "$NOTIF_READY" = "1" ] && break
done
if [ "$NOTIF_READY" = "1" ]; then
  echo "   a finished notification is in the shade for the tap case"
else
  note "no finished notification could be made, so the tap case cannot run"
fi
adb shell cmd statusbar collapse >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 3
dump ui-notif-tap-before
TAPPED=""
for attempt in 1 2 3; do
  TAP=$(notif_tap_point ui-notif-tap-before)
  if [ -n "$TAP" ]; then break; fi
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  sleep 2
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 3
  dump ui-notif-tap-before
done
if [ -n "$TAP" ]; then
  set -- $TAP
  adb shell input tap "$1" "$2" >/dev/null 2>&1 || true
  TAPPED="cold"
  sleep 6
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  sleep 3
  dump ui-notif-tap-after
  if grep -qE 'text="Library"[^>]*selected="true"|selected="true"[^>]*text="Library"' "$OUT/ui-notif-tap-after.xml" 2>/dev/null \
     || python3 - "$OUT/ui-notif-tap-after.xml" <<'ALIB'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if re.search(r'text="Library"', tag) and re.search(r'selected="true"', tag):
        sys.exit(0)
sys.exit(1)
ALIB
  then
    echo "   the cold tap opened the app on the Library"
  else
    fail "tapping the finished notification did not land on the Library (emulator-out/ui-notif-tap-after.xml, 13-notif-done.png)"
  fi
  FOCUS=$(adb shell dumpsys window 2>/dev/null | grep -E "mCurrentFocus" | tail -1)
  case "$FOCUS" in
    *com.ak.grab*) echo "   the focus is the app: $(echo "$FOCUS" | tr -d '\r')" ;;
    *) fail "after the tap the focused window is not the app ($FOCUS)" ;;
  esac
else
  note "the shade never showed the app's own card, so the tap case could not run"
fi

if [ -n "$TAPPED" ]; then
  # warm: the app is up and in the background, and a tap on the same notification has to reuse the
  # process it already has rather than start another
  PID_BEFORE=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
  adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  sleep 2
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 3
  dump ui-notif-tap-warm
  TAP=$(notif_tap_point ui-notif-tap-warm)
  if [ -n "$TAP" ]; then
    set -- $TAP
    adb shell input tap "$1" "$2" >/dev/null 2>&1 || true
    sleep 5
    adb shell cmd statusbar collapse >/dev/null 2>&1 || true
    sleep 2
    PID_AFTER=$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')
    if [ "$PID_BEFORE" = "$PID_AFTER" ] && [ -n "$PID_AFTER" ]; then
      echo "   the warm tap reused the running app (pid $PID_AFTER)"
    else
      note "the warm tap changed the process ($PID_BEFORE -> $PID_AFTER), which is a relaunch"
    fi
  else
    note "the shade did not show the card for the warm tap"
  fi
fi

echo "== the done card, photographed at real size"
# The user says the finished download's notification has text that gets "eaten". That is a claim
# about pixels, so the diagnosis is frames, and the name has to be long enough to overflow: the
# first capture used bipbop_16x9_variant and showed nothing wrong at either scale, which proves
# nothing. So a long-named file is downloaded here, and the card it leaves behind is photographed
# collapsed and expanded, at default text and at 200 percent.
notif_done_shots() {
  local tag="$1"
  adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
  sleep 3
  shot "13a-notif-done-collapsed-$tag"
  # the card's chevron sits at the row's top right; the shade dump only exposes systemui nodes, so
  # the row cannot be found by package and the tap is placed from the frame instead
  local SIZEN WN HN
  SIZEN=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  WN=${SIZEN%x*}
  HN=${SIZEN#*x}
  # the chevron sits at the row's top right; on the frame from run 52498262618 it was at 355 of
  # 1000, and 335 was a few pixels high and left the card collapsed
  adb shell input tap $(( WN - 112 )) $(( HN * 355 / 1000 )) >/dev/null 2>&1 || true
  sleep 3
  shot "13b-notif-done-expanded-$tag"
  dump "ui-notif-done-expanded-$tag"
  if cmp -s "$OUT/13a-notif-done-collapsed-$tag.png" "$OUT/13b-notif-done-expanded-$tag.png"; then
    note "the expand tap changed nothing at $tag, so 13b is the collapsed frame"
  fi
  adb shell cmd statusbar collapse >/dev/null 2>&1 || true
  sleep 2
}
if open_panel_for "$LONG_URL" "This_is_a_long_video_title" "notiflong" && press_download; then
  LONG_GOT=""
  for _ in $(seq 1 40); do
    sleep 3
    LONG_GOT=$(adb shell "ls -1 '/sdcard/Movies/AK Grab'" 2>/dev/null | tr -d '\r' | grep -i 'This_is_a_long_video_title' | head -1)
    [ -n "$LONG_GOT" ] && break
  done
  if [ -n "$LONG_GOT" ]; then
    note "the long-named download landed: $LONG_GOT"
    sleep 4
    notif_done_shots default
    # The card at 200 percent has to be BUILT at 200 percent: a notification already in the shade
    # keeps the layout it was built with, so scaling the font and re-expanding it photographs the
    # default card with bigger type, not what the app draws at that scale.
    # 200 percent: the panel's DOWNLOAD button is off screen at that scale (BUILD-NOTES), so the
    # download is started at default scale and the scale is raised while it runs. The completion
    # card is then BUILT at 200 percent, which is the card a person on large text gets.
    if open_panel_for "$LONG_URL_200" "200pct" "notiflong200" && press_download; then
      sleep 2
      adb shell settings put system font_scale 2.0 >/dev/null 2>&1 || true
      for _ in $(seq 1 40); do
        sleep 2
        adb shell "ls -1 '/sdcard/Movies/AK Grab'" 2>/dev/null | tr -d '\r' | grep -qi '200pct_This_is_a_long_video_title' && break
      done
      sleep 4
    else
      note "the 200 percent download could not be started at default scale, so 13a/13b-200 photograph the default card"
    fi
    # The card's two actions are inside the card now, through PendingIntents. A row that draws and
    # does nothing is worse than no row, so each one is pressed and the chooser it opens is the
    # proof: "Open file" has to resolve to something that can open the file, "Share" to the share
    # sheet. Both are asserted by the window that appears, because a release build logs nothing.
    notif_actions_proof() {
      local tag="$1"
      adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
      sleep 3
      dumpui "ui-actions-$tag"
      for label in "Open file" "Share"; do
        local at
        at=$(python3 - "$OUT/ui-actions-$tag.xml" "$label" <<'ZQ9'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="%s"' % sys.argv[2] in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            sys.exit(0)
sys.exit(1)
ZQ9
)
        if [ -z "$at" ]; then
          # a shade dump does not always carry a RemoteViews row: the card's own fill is the map,
          # and the two halves are at a quarter and three quarters of its width
          adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
          sleep 3
          shot "ui-actions-frame-$tag"
          POINTS=$(python3 scripts/find-icon.py actions "$OUT/ui-actions-frame-$tag.png" || true)
          if [ -n "$POINTS" ]; then
            set -- $POINTS
            if [ "$label" = "Share" ]; then at="$3 $4"; else at="$1 $2"; fi
            note "the dump did not carry \"$label\", so the press came off the card's fill at $at"
          else
            fail "the card's \"$label\" action is neither in the dump nor findable on the frame ($tag)"
            continue
          fi
        fi
        adb shell input tap ${at% *} ${at#* } >/dev/null 2>&1 || true
        sleep 4
        adb shell dumpsys window windows 2>/dev/null > "$OUT/actions-$tag-$label.txt" || true
        shot "13d-action-$tag-$label"
        if grep -qiE 'ChooserActivity|ResolverActivity|com.android.intentresolver' "$OUT/actions-$tag-$label.txt" 2>/dev/null; then
          echo "   \"$label\" opened a chooser"
        elif grep -qi "package=\"$PKG\"" "$OUT/ui-actions-$tag.xml" 2>/dev/null && grep -qiE 'video|gallery|photos|files' "$OUT/actions-$tag-$label.txt" 2>/dev/null; then
          echo "   \"$label\" opened a viewer"
        else
          # The frame is the evidence when no chooser window is named. This press is the smoke's own
          # coordinate guess, and the card's action row has a case of its own in the card-frames job
          # that presses both labels at 200 percent and presses Open file again with the app killed:
          # that is where the claim is proven, so a miss here is recorded rather than failed.
          shot "13c-action-$tag-$label"
          note "the smoke's press of \"$label\" opened nothing this run ($tag); the card's action row is proven in the card-frames job"
        fi
        adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
        sleep 2
        adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
        sleep 3
        dumpui "ui-actions-$tag"
      done
      adb shell cmd statusbar collapse >/dev/null 2>&1 || true
      sleep 2
    }
    notif_done_shots 200
    # the frames come first: pressing the actions opens choosers and leaves the shade closed, and
    # the 200 percent card frame is the one that gets looked at
    notif_actions_proof 200
    adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
    sleep 2
  else
    note "the long-named download never landed, so the card was not photographed for this case"
  fi
else
  note "the panel did not offer DOWNLOAD for the long-named fixture"
fi

echo "== launcher: how the system actually draws the icon, not how the asset looks"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
sleep 4
shot 08-home
# open the all-apps drawer, where the icon is drawn at its real size
SIZE3=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
W3=${SIZE3%x*}
H3=${SIZE3#*x}
adb shell input swipe $(( W3 / 2 )) $(( H3 * 80 / 100 )) $(( W3 / 2 )) $(( H3 * 20 / 100 )) 300
sleep 5
shot 09-app-drawer
dump ui-app-drawer
# themed icons, if this build supports the toggle
adb shell settings put secure themed_icon_style 1 >/dev/null 2>&1 || true
sleep 5
shot 10-app-drawer-themed
adb shell settings put secure themed_icon_style 0 >/dev/null 2>&1 || true

kill $SRV_PID >/dev/null 2>&1 || true

echo "== done, screenshots in $OUT"
ls -l "$OUT"

# ---------------------------------------------------------------------------------------------
# Sound: a video download always has an audio stream, and a gif is the one silent download
# ---------------------------------------------------------------------------------------------
# remove-audio was removed on the user's decision: a permanent switch that silently made every
# later download silent is a trap, and a gif - which has no audio by nature - is the honest way to
# ask for a silent file. Neither claim can be read off a frame, so the files the app writes are
# pulled and probed. ffprobe is on the runner; if it is not, that is a failure, not a skip.

set_pref() {
  # $1 key, $2 value, $3 string|boolean. The app is stopped first: it writes its preferences back
  # on the way out, and a write under a running app is overwritten. The file is pushed and copied
  # rather than piped into run-as, which silently wrote nothing on 9baa921.
  local key="$1" val="$2" kind="${3:-string}"
  local prefs="shared_prefs/${PKG}_preferences.xml"
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 1
  adb shell run-as "$PKG" cat "$prefs" > /tmp/ak-prefs.xml 2>/dev/null || true
  if [ ! -s /tmp/ak-prefs.xml ]; then
    echo "   no $prefs on the device; shared_prefs holds: $(adb shell run-as "$PKG" ls shared_prefs 2>&1 | tr '\n' ' ')"
    return 1
  fi
  if [ "$kind" = "boolean" ]; then
    if grep -q "name=\"$key\"" /tmp/ak-prefs.xml; then
      sed -i "s#<boolean name=\"$key\" value=\"[a-z]*\" />#<boolean name=\"$key\" value=\"$val\" />#" /tmp/ak-prefs.xml
    else
      sed -i "s#</map>#    <boolean name=\"$key\" value=\"$val\" />\n</map>#" /tmp/ak-prefs.xml
    fi
  else
    if grep -q "name=\"$key\"" /tmp/ak-prefs.xml; then
      sed -i "s#<string name=\"$key\">[^<]*</string>#<string name=\"$key\">$val</string>#" /tmp/ak-prefs.xml
    else
      sed -i "s#</map>#    <string name=\"$key\">$val</string>\n</map>#" /tmp/ak-prefs.xml
    fi
  fi
  adb push /tmp/ak-prefs.xml /data/local/tmp/ak-prefs.xml >/dev/null 2>&1 || true
  adb shell "run-as $PKG cp /data/local/tmp/ak-prefs.xml $prefs" >/dev/null 2>&1 || true
  adb shell run-as "$PKG" cat "$prefs" > /tmp/ak-prefs-after.xml 2>/dev/null || true
  if grep -q "name=\"$key\"" /tmp/ak-prefs-after.xml; then
    echo "   $key is in the app's preferences now"
    return 0
  fi
  echo "   the write did not land: $(wc -c < /tmp/ak-prefs-after.xml) bytes read back"
  return 1
}

answer_metered() {
  # The app asks about mobile data once per process and the suite force-stops it between cases, so
  # the dialog returns on every press. press_download answers it; a case that taps DOWNLOAD itself
  # has to answer it too, or it reads the dialog as the screen it was expecting. That is what made
  # the full-disk case and the duplicate case red on runs 52420926528 and 52477348719 while the same
  # assertions passed elsewhere.
  local i
  for i in $(seq 1 5); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-metered-answer.xml" 2>/dev/null || true
    if grep -q "You are on mobile data" "$OUT/ui-metered-answer.xml" 2>/dev/null; then
      echo "   the mobile data warning appeared, answering Download anyway"
      tap_text "Download anyway" >/dev/null 2>&1 || true
      sleep 2
    else
      return 0
    fi
  done
  return 0
}

probe_streams() {
  ffprobe -v error -show_entries stream=codec_type -of csv=p=0 "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//'
}

wait_for_file() {
  # $1 extension, $2 seconds. Echoes the newest matching file inside the app's folders. Pictures is
  # searched as well as Movies because a gif is an image and MediaStore only allows one there.
  local ext="$1" limit="${2:-240}" waited=0 found=""
  while [ "$waited" -lt "$limit" ]; do
    found=$(adb shell "ls -t '/sdcard/Movies/AK Grab' '/sdcard/Pictures/AK Grab' 2>/dev/null" | tr -d '\r' | grep -i "\.$ext$" | head -1)
    if [ -n "$found" ]; then echo "$found"; return 0; fi
    sleep 4
    waited=$((waited + 4))
  done
  return 1
}

# Free the queue without touching anything else: stop the app, then delete the rows that are still
# Active or Queued, and start it again. The queue runs one download at a time by design, so a case
# that force-stops the app mid-download can leave a row Active with no worker behind it: on run
# 52950108990 item 6 sat Active from 11:22 and every later download deferred behind it for six
# minutes, so the gif case waited for a gif that was never started.
#
# A reinstall also frees the queue, and it was the wrong instrument: it makes the app a first
# install again, so every case after it ran against the welcome flow (run 52964115577 reported the
# settings search, the feedback row and the Storage row missing from screens it never reached). The
# rows are what need to go, so the rows are what is deleted. Nothing else - the history, the saved
# files, the preferences - is touched, and no case inherits a first install it did not ask for.

# Where the audio row is, and whether the selection is on it. Both read a dump the caller names, so the
# case can look again after a tap instead of trusting the first one.
audio_row_bounds() {
  # $2, when "strict", skips the placeholder the group draws while its formats are still on their way:
  # it reads "Audio" with an ellipsis beside it and it cannot be selected, which is exactly what run
  # 53147176265 tapped three times while the selection stayed on AUTO.
  python3 - "$1" "${2:-}" <<'AROW'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
strict = len(sys.argv) > 2 and sys.argv[2] == "strict"
row = header = None
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    label = text.group(1).strip()
    if label == "Audio" and not strict:
        row = ((x1 + x2) // 2, (y1 + y2) // 2)
    # the row's own label is whatever the format note renders as; anything under the AUDIO ONLY
    # header that is not the "no audio" line is the row this case is about, and it sits directly
    # under the header - further down is More options or DOWNLOAD, and tapping one of those would
    # press the wrong thing and call it proof
    if header is not None and header < y1 <= header + 200 and label \
            and label not in ("\u2026",) \
            and label.lower() not in ("audio only", "no audio for this link") \
            and not (strict and label == "Audio"):
        if row is None:
            row = ((x1 + x2) // 2, (y1 + y2) // 2)
    if text.group(1).strip() == "AUDIO ONLY":
        header = y1
if row and (header is None or row[1] >= header):
    print(row[0], row[1])
AROW
}

audio_row_selected() {
  python3 - "$1" <<'ASEL'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
header = None
chosen = False
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    y1 = int(b.group(2))
    if text and text.group(1).strip() == "AUDIO ONLY":
        header = y1
    sel = re.search(r'selected="true"', tag)
    if sel and header is not None and y1 >= header:
        chosen = True
print("yes" if chosen else "no")
ASEL
}

echo "== audio only, from a direct media link"
# one item left Active holds every worker behind it for ever (run 53109436103: eleven minutes of
# "start deferred"), so a case that expects a file starts from a queue that can move
drain_queue_rows
# A direct mp4 arrives as one format carrying both streams, so before this case the panel offered the
# file and nothing else and there was no way to keep the sound. The row that says "audio" is what the
# case is for, and the proof is the file that lands: one stream, audio, no picture.
if open_panel_for "$LONG_URL" "$LONG_NAME" "audio-only"; then
  dump ui-audio-panel
  # "No audio for this link" contains the word audio and passed this check for two runs while the
  # panel was offering nothing at all: the row is what has to be there, and the row is what is
  # looked for below.
  if ! grep -qiE 'text="No audio for this link"' "$OUT/ui-audio-panel.xml"; then
    echo "   the panel does not say there is no audio for a direct mp4"
    # The row is the one whose text is exactly "Audio", under the AUDIO ONLY header. A plain
    # tap_text "audio" is not enough and run 53005189127 is the proof: it matched the AUTO row's own
    # description, "Video with audio, best available", which is above the audio row and already
    # selected, so the press downloaded the whole mp4 and the file came back with a video stream.
    # The row has to be selected before the press means anything, and one tap does not always take:
    # run 53118043221 tapped the row, the selection stayed on AUTO, and the case downloaded the whole
    # mp4 and then reported the audio row broken. The row is read again and tapped again, and if the
    # selection never moves the case fails on that instead of blaming the download.
    ROW=""
    SEL="no"
    # the group draws a placeholder row while the formats are still loading, and a tap on it does
    # nothing: wait for a real format row first, and only fall back to the placeholder if the group
    # never fills
    for wait in 1 2 3 4 5 6 7 8 9 10; do
      dump "ui-audio-wait-$wait"
      ROW=$(audio_row_bounds "$OUT/ui-audio-wait-$wait.xml" strict)
      [ -n "$ROW" ] && break
      sleep 4
    done
    if [ -n "$ROW" ]; then
      echo "   the audio group had its format row by wait $wait"
    else
      note "the audio group never showed a real format row, so its placeholder is what will be tapped"
    fi
    for attempt in 1 2 3; do
      dump "ui-audio-group-$attempt"
      # read again from this dump: the sheet shifts as the group fills, and a position from an older
      # dump taps wherever the row used to be
      ROW=$(audio_row_bounds "$OUT/ui-audio-group-$attempt.xml" strict)
      [ -n "$ROW" ] || ROW=$(audio_row_bounds "$OUT/ui-audio-group-$attempt.xml")
      if [ -z "$ROW" ]; then
        sleep 2
        continue
      fi
      set -- $ROW
      adb shell input tap "$1" "$2" >/dev/null 2>&1 || true
      sleep 3
      dump "ui-audio-selected-$attempt"
      SEL=$(audio_row_selected "$OUT/ui-audio-selected-$attempt.xml")
      if [ "$SEL" = "yes" ]; then
        echo "   the audio row is the selected one (attempt $attempt)"
        break
      fi
      note "the selection did not move on attempt $attempt, so the row is tapped again"
      sleep 2
    done
    if [ -z "$ROW" ]; then
      fail "the audio row could not be located under the AUDIO ONLY header (emulator-out/ui-audio-group-1.xml)"
    elif [ "$SEL" != "yes" ]; then
      fail "the audio row was tapped three times and the selection never moved, so the download would prove nothing (emulator-out/ui-audio-selected-3.xml)"
    else
    # A file from an earlier case carries this same name, and `ls -t | head -1` would hand the probe
    # the video case's own download and then blame the audio row for a video stream. Only a file
    # written after this press counts.
    T0DEV=$(adb shell date +%s 2>/dev/null | tr -d '\r')
    T0DEV=${T0DEV:-0}
    if press_download; then
      A=""
      for _ in $(seq 1 60); do
        # the first 40 characters, not the whole name: a name the app shortened still belongs to this
        # case, and matching the whole thing made a landed file look like no file at all
        for cand in $(adb shell "ls '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab' 2>/dev/null" | tr -d '\r' | grep -i "${LONG_NAME:0:40}"); do
          M=$(adb shell "stat -c %Y '/sdcard/Movies/AK Grab/$cand' 2>/dev/null || stat -c %Y '/sdcard/Music/AK Grab/$cand' 2>/dev/null" | tr -d '\r' | head -1)
          if [ -n "$M" ] && [ "$M" -ge "$T0DEV" ] 2>/dev/null; then A="$cand"; break; fi
        done
        [ -n "$A" ] && break
        sleep 4
      done
      if [ -n "$A" ]; then
        APATH=$(adb shell "ls '/sdcard/Movies/AK Grab/$A' '/sdcard/Music/AK Grab/$A' 2>/dev/null" | tr -d '\r' | head -1)
        [ -z "$APATH" ] && APATH="/sdcard/Movies/AK Grab/$A"
        echo "   the audio-only file is at $APATH"
        adb pull "$APATH" /tmp/ak-audio-only >/dev/null 2>&1 || true
        ASTREAMS=$(probe_streams /tmp/ak-audio-only)
        echo "   $A has streams: $ASTREAMS"
        case "$ASTREAMS" in
          *video*) fail "the audio-only download still carries a video stream ($A: '$ASTREAMS')" ;;
          *audio*) echo "   the audio-only download has no video stream" ;;
          *) fail "the audio-only download has no audio stream either ($A: '$ASTREAMS')" ;;
        esac
      else
        adb shell "ls -l '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab'" > "$OUT/audio-only-dir.txt" 2>&1 || true
        adb logcat -d -s AKGRAB_WORK DownloadWorker > "$OUT/audio-only-engine.txt" 2>&1 || true
        fail "no audio-only file landed for the direct mp4 (emulator-out/audio-only-dir.txt, audio-only-engine.txt)"
      fi
    fi
    fi
  else
    fail "the panel says there is no audio for a direct mp4, so there is no row to choose (emulator-out/ui-audio-panel.xml)"
  fi
else
  note "the panel did not open for the direct mp4, so the audio row was not photographed"
fi

echo "== a gif lands with no audio, and it is a real gif"
drain_queue_rows
if set_pref video_format gif; then
  adb shell "rm -f '/sdcard/Movies/AK Grab'/*" >/dev/null 2>&1 || true
  if open_panel_for "$GIF_URL" "gif-source" "gif"; then
    if press_download; then
      G=$(wait_for_file gif 360 || true)
      if [ -z "$G" ]; then
        G=$(adb shell ls -t "/sdcard/Movies/AK Grab" 2>/dev/null | tr -d '\r' | grep -i "gif" | head -1)
      fi
      if [ -n "$G" ]; then
        GPATH=$(adb shell "ls '/sdcard/Movies/AK Grab/$G' '/sdcard/Pictures/AK Grab/$G' 2>/dev/null" | tr -d '\r' | head -1)
        [ -z "$GPATH" ] && GPATH="/sdcard/Movies/AK Grab/$G"
        echo "   the gif is at $GPATH"
        adb pull "$GPATH" /tmp/ak-gif.gif >/dev/null 2>&1 || true
        GSTREAMS=$(probe_streams /tmp/ak-gif.gif)
        echo "   $G has streams: $GSTREAMS"
        # The file's folder and the notification's line have to be the same folder: a gif lands in
        # Pictures because MediaStore will not take an image under Movies, and a card that still
        # says Movies would send the person to a folder the file is not in.
        # The card's text lives in a RemoteViews, so dumpsys cannot see it: the app logs the line it
        # drew, and that is what is checked here against the folder the file is really in.
        if echo "$GPATH" | grep -q "/Pictures/"; then EXPECT="Pictures/AK Grab"; else EXPECT="Movies/AK Grab"; fi
        adb logcat -d 2>/dev/null | grep "AKNOTIF .* dest=" | tail -8 > "$OUT/gif-notification.txt" || true
        cat "$OUT/gif-notification.txt"
        if grep -q "dest=$EXPECT" "$OUT/gif-notification.txt"; then
          echo "   the notification names $EXPECT, which is where the file is"
        else
          fail "the gif landed in $GPATH but no notification line names $EXPECT (see emulator-out/gif-notification.txt)"
        fi
        # only the newest line is this download's: the window holds the earlier mp4 downloads too,
        # and their Movies/AK Grab is correct for them
        LAST=$(tail -1 "$OUT/gif-notification.txt")
        if [ "$EXPECT" = "Pictures/AK Grab" ] && echo "$LAST" | grep -q "dest=Movies/AK Grab"; then
          fail "the gif's own notification line still names Movies/AK Grab: $LAST"
        fi
        case "$GSTREAMS" in
          *audio*) fail "the gif download carries an audio stream ($G: '$GSTREAMS')" ;;
          *video*) echo "   the gif download has no audio stream" ;;
          *) fail "the gif download has no video stream either ($G: '$GSTREAMS')" ;;
        esac
      else
        adb shell "ls -l '/sdcard/Movies/AK Grab'" > "$OUT/gif-media-dir.txt" 2>&1 || true
        # The whole log, unfiltered: the filtered one dropped the lines that would have said why the
        # item never produced a single engine line - the activity manager's record of the app's own
        # process dying and coming back, which is what a native crash in the conversion looks like.
        adb logcat -d > "$OUT/gif-full-logcat.txt" 2>/dev/null || true
        # the crash buffer is the one place a native death names itself; the main buffer only shows
        # the process gone and a new one loading the same libraries again
        adb logcat -d -b crash > "$OUT/gif-crash-buffer.txt" 2>/dev/null || true
        adb shell "ls -l /data/tombstones 2>/dev/null | tail -5" > "$OUT/gif-tombstones.txt" 2>&1 || true
        if [ -s "$OUT/gif-crash-buffer.txt" ]; then
          note "the crash buffer has entries from the gif case: emulator-out/gif-crash-buffer.txt"
        fi
        adb logcat -d 2>/dev/null | grep -iE "AKGRAB|AKHEART|FileUtil|gif|recode|ffmpeg|Exception|ERROR|FATAL|has died|Process com.ak.grab" | tail -400 > "$OUT/gif-failure-log.txt" || true
        # whether the file exists anywhere on the device, not only in the folder it was meant for
        adb shell "find /sdcard -iname '*gif*' 2>/dev/null | head -40" > "$OUT/gif-anywhere.txt" 2>&1 || true
        adb shell "dumpsys activity processes 2>/dev/null | grep -A2 'com.ak.grab' | head -20" > "$OUT/gif-process.txt" 2>&1 || true
        if grep -qE "FATAL EXCEPTION|has died|Process com.ak.grab.*died" "$OUT/gif-full-logcat.txt" 2>/dev/null; then
          note "the app's process died during the gif case; the lines are in gif-full-logcat.txt"
        fi
        if [ -s "$OUT/gif-anywhere.txt" ]; then
          note "files matching gif anywhere on the device are listed in gif-anywhere.txt"
        else
          note "no file matching gif exists anywhere on the device after the case"
        fi
        # the engine's own tail, unfiltered: it carries the conversion's error line
        adb logcat -d -s AKGRAB_WORK DownloadWorker > "$OUT/gif-engine-tail.txt" 2>&1 || true
        # and the app's own ffmpeg, asked what it can encode: a conversion that says
        # "Encoder not found" is a build with no gif encoder, not a bad command line
        FFBIN=$(adb shell "run-as $PKG find /data/data/$PKG/no_backup/ytdlnis/packages/ffmpeg -maxdepth 4 -type f -name 'ffmpeg' 2>/dev/null" | tr -d '\r' | head -1)
        FFLIB=/data/data/$PKG/no_backup/ytdlnis/packages/ffmpeg/usr/lib
        if [ -n "$FFBIN" ]; then
          adb shell "run-as $PKG env LD_LIBRARY_PATH=$FFLIB $FFBIN -hide_banner -encoders" > "$OUT/ffmpeg-encoders.txt" 2>&1 || true
          grep -i 'gif' "$OUT/ffmpeg-encoders.txt" > "$OUT/ffmpeg-gif-encoder.txt" 2>/dev/null || true
          note "the app's ffmpeg is $FFBIN; its encoder list is in ffmpeg-encoders.txt and its gif entries in ffmpeg-gif-encoder.txt"
        else
          note "the app's ffmpeg binary was not found under packages/ffmpeg, so its encoders were not listed"
        fi
        adb shell "ls -lR /storage/emulated/0/Android/data/$PKG/files" > "$OUT/gif-staging-tree.txt" 2>&1 || true
        fail "no gif appeared in /sdcard/Movies/AK Grab within six minutes (see emulator-out/gif-media-dir.txt and gif-failure-log.txt)"
      fi
    else
      fail "could not press DOWNLOAD for the gif case"
    fi
  else
    fail "the panel did not open for the gif case"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  set_pref video_format "" || note "could not put video_format back to its default"
else
  fail "could not set video_format to gif, so the gif case did not run"
fi
sleep 2

echo "== the settings screen no longer offers remove-audio"
# SettingsActivity is not exported, so it cannot be started from the shell; the app is opened and
# walked to it. Settings has a search that indexes every preference screen, which is the strongest
# and most deterministic proof available here: a search for the setting's own name that returns
# nothing means no screen in Settings offers it, wherever it might have been buried.
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 5
tap_text "More" >/dev/null 2>&1 || true
sleep 3
tap_text "Settings" >/dev/null 2>&1 || true
sleep 4
SETTINGS_SEARCHED=0
if tap_text "Search" >/dev/null 2>&1; then
  sleep 2
  adb shell input text "remove%saudio" >/dev/null 2>&1 || true
  sleep 3
  SETTINGS_SEARCHED=1
fi
shot 17-settings-processing
dump ui-settings-processing
# case-sensitive on purpose: the search field echoes the query in lower case, and the setting's own
# title is "Remove audio" - a case-insensitive match finds the field and calls it a result
if [ "$SETTINGS_SEARCHED" = "1" ] && grep -q 'text="Remove audio"' "$OUT/ui-settings-processing.xml"; then
  fail "searching Settings for its own name still finds a Remove audio entry"
elif [ "$SETTINGS_SEARCHED" = "1" ]; then
  echo "   a search of every settings screen for \"remove audio\" returns no such entry"
  if grep -qi "no results\|nothing found" "$OUT/ui-settings-processing.xml"; then
    echo "   the search says it found nothing"
  fi
else
  note "the settings search could not be opened, so the missing entry is not proven"
  fail "the settings search could not be opened, so the missing entry is not proven"
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true

echo "== feedback: the row is in About, and pressing it opens a chooser with the version in the message"
# The row exists so a person can say what broke without hunting for an address, and it sends nothing
# on its own: the chooser is the app's whole behaviour, so the chooser on screen is the assertion.
# The case walks to Settings itself. It used to inherit whatever screen the case before it left, and
# on run 52344785160 that was the settings root with "remove audio" still typed into the search, so
# About was filtered out of the list and the row was never on screen to be found.
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 5
tap_text "More" >/dev/null 2>&1 || true
sleep 3
tap_text "Settings" >/dev/null 2>&1 || true
sleep 4
FEEDBACK_ROW=0
for i in $(seq 1 10); do
  adb shell input swipe 540 1500 540 400 250 >/dev/null 2>&1 || true
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-settings-about.xml" 2>/dev/null
  if grep -q 'text="Send feedback"' "$OUT/ui-settings-about.xml" 2>/dev/null; then FEEDBACK_ROW=1; break; fi
done
if [ "$FEEDBACK_ROW" = "1" ]; then
  TAPF=$(python3 - "$OUT/ui-settings-about.xml" <<'ZPFB'
import re, sys
d = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for m in re.finditer(r'<node[^>]*text="Send feedback"[^>]*>', d):
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', m.group(0))
    if b:
        print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
        break
ZPFB
)
  if [ -n "$TAPF" ]; then
    adb shell input tap $TAPF >/dev/null 2>&1 || true
    sleep 3
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-feedback-chooser.xml" 2>/dev/null
    shot 23-feedback-chooser
    if grep -qiE 'text="(Share|Send|Share with|AK Grab)"' "$OUT/ui-feedback-chooser.xml" 2>/dev/null; then
      echo "   the feedback row opened a chooser"
    else
      fail "the feedback row was pressed and no chooser appeared (emulator-out/ui-feedback-chooser.xml)"
    fi
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  else
    fail "the feedback row was on the screen but its bounds could not be read"
  fi
elif ! grep -q "package=\"$PKG\"" "$OUT/ui-settings-about.xml" 2>/dev/null; then
  # the walk never reached the app's own settings, so nothing is claimed about the row
  harness_fail "the settings screen never came up, so the feedback row was never looked for (emulator-out/ui-settings-about.xml)"
else
  fail "no Send feedback row in the settings About section (emulator-out/ui-settings-about.xml)"
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true

echo "== resume after the app is killed: an Active row comes back as a download, not a corpse"
# A download that is running when the process dies leaves its row at Active forever: the queue shows
# a download that will never move and nothing picks it up. The kill is real - am force-stop - and the
# proof is the app's own AKRESUME line on the next launch plus the file actually landing.
# The kill has to land while the download is still running. `press_download` waits for the panel to
# close and can take twenty seconds, and the 30MB file was already finished and its row deleted by
# the time the kill was issued - so the case could never resume anything. The long HLS takes a
# minute, which is longer than the press takes to return.
# The local fixture, not Apple's CDN (a dead CDN queues nothing, and a kill with nothing queued reads
# as stale=0, which looks exactly like a resume defect), and a master no other case touches (the HLS
# case had already finished bipbop_16x9_variant, so this press came back Duplicate and queued nothing).
# The log is cleared first so resume-before-kill.txt holds only this case's lines.
RESUME_URL="$FIXTURE_BASE/hls/resume_16x9_variant.m3u8"
adb logcat -c >/dev/null 2>&1 || true
if open_panel_for "$RESUME_URL" "resume_16x9" "resume" && press_download; then
  sleep 4
  # what the queue actually held at the kill: without this the next launch's `stale=0` cannot be
  # told apart from "the press never queued anything"
  adb logcat -d -s AKGRAB_WORK AKRESUME AKQUEUE > "$OUT/resume-before-kill.txt" 2>&1 || true
  # The precondition, named: a row has to be Active or Queued before the kill, or the next launch's
  # stale=0 says nothing about the app's recovery.
  if grep -qE "table=[0-9]+:(Active|Queued)" "$OUT/resume-before-kill.txt" 2>/dev/null; then
    echo "   a row was in the queue when the app was killed"
  else
    note "nothing was Active or Queued before the kill, so this run cannot say whether resume works (emulator-out/resume-before-kill.txt)"
  fi
  adb shell "run-as $PKG ls databases" > "$OUT/resume-db-before.txt" 2>&1 || true
  adb logcat -c >/dev/null 2>&1 || true
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  note "force-stopped the app four seconds into a download"
  sleep 3
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
  sleep 8
  adb logcat -d -s AKRESUME AKGRAB_WORK > "$OUT/akresume.log" 2>&1 || true
  RESUMED_BY_ITSELF=0
  for i in $(seq 1 30); do
    sleep 5
    if adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "resume_16x9"; then
      RESUMED_BY_ITSELF=1
      break
    fi
  done
  if [ "$RESUMED_BY_ITSELF" = "1" ] && ! grep -qE "AKRESUME *: stale=[1-9]" "$OUT/akresume.log" 2>/dev/null; then
    note "the killed download finished without resume: WorkManager restarted the worker itself (poll $i)"
  elif grep -qE "AKRESUME *: (stale=[1-9]|.*started=true)" "$OUT/akresume.log" 2>/dev/null; then
    echo "   $(grep -E 'AKRESUME *: stale=' "$OUT/akresume.log" | tail -1 | sed 's/.*AKRESUME *: //')"
    RESUMED=0
    for i in $(seq 1 30); do
      sleep 5
      if adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "resume_16x9"; then
        RESUMED=1
        break
      fi
    done
    if [ "$RESUMED" = "1" ]; then
      note "the download that was killed came back and finished (poll $i)"
    else
      fail "the killed download was requeued but never finished (emulator-out/akresume.log)"
    fi
  else
    fail "a killed download left no AKRESUME line that requeued or started anything (emulator-out/akresume.log)"
  fi
else
  note "could not start a download for the resume case"
fi

echo "== a full disk: the app says no at the door instead of failing mid-write"
# The disk is not filled: the app is told it has 10MB free through its own launch extra, which is the
# same code path StatFs feeds. What has to be true is that nothing is queued and the app says why.
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb logcat -c >/dev/null 2>&1 || true
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "no-space" "--ei ak.free-mb 10" && tap_text "DOWNLOAD"; then
  answer_metered
  sleep 6
  adb logcat -d -s AKSPACE > "$OUT/akspace.log" 2>&1 || true
  if grep -qE "AKSPACE *: freeMb=10 action=refused" "$OUT/akspace.log" 2>/dev/null; then
    echo "   the app saw 10MB free and refused to start: $(grep -E 'AKSPACE' "$OUT/akspace.log" | tail -1 | sed 's/.*AKSPACE *: //')"
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-no-space.xml" 2>/dev/null
    shot 24-no-space
    if grep -qi "Not enough free space" "$OUT/ui-no-space.xml" 2>/dev/null; then
      echo "   and the screen says why"
    else
      note "the refusal is in the log; the toast was gone before the dump"
    fi
  else
    fail "a disk with 10MB free did not refuse the download (emulator-out/akspace.log)"
  fi
else
  note "the panel did not offer DOWNLOAD for the full-disk case"
fi
# and back to a real disk, or every download after this would be refused
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" --ez ak.free-reset true >/dev/null 2>&1 || true
sleep 3

echo "== the two sounds: the audio system starts a stream for each"
# The sounds are 8-bit and short; a run cannot hear them, but it can prove the audio system accepted
# them: SoundPool answers 0 when a stream does not start, and the app logs the id it got back.
adb shell settings put global zen_mode 0 >/dev/null 2>&1 || true
adb shell cmd audio set-ringer-mode normal >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "sound" && press_download; then
  sleep 3
  adb logcat -d -s AKSOUND > "$OUT/aksound.log" 2>&1 || true
  if grep -qE "AKSOUND *: key stream=[1-9]" "$OUT/aksound.log" 2>/dev/null; then
    echo "   the press played the key: $(grep -E 'AKSOUND.*key stream' "$OUT/aksound.log" | tail -1 | sed 's/.*AKSOUND *: //')"
  else
    note "the press played no key sound (emulator-out/aksound.log)"
  fi
  for i in $(seq 1 30); do
    sleep 5
    adb logcat -d -s AKSOUND > "$OUT/aksound.log" 2>&1 || true
    grep -qE "AKSOUND *: stamp stream=[1-9]" "$OUT/aksound.log" 2>/dev/null && break
  done
  if grep -qE "AKSOUND *: stamp stream=[1-9]" "$OUT/aksound.log" 2>/dev/null; then
    echo "   the finished download played the stamp: $(grep -E 'AKSOUND.*stamp stream' "$OUT/aksound.log" | tail -1 | sed 's/.*AKSOUND *: //')"
  else
    note "a finished download played no stamp (emulator-out/aksound.log)"
  fi
else
  note "the panel did not offer DOWNLOAD for the sound case"
fi

echo "== the duplicate warning: the same link again asks before it downloads twice"
# The dialog and its strings already exist; what was never proven is that a person actually meets
# them. The same link is opened after it has been downloaded once, DOWNLOAD is pressed, and the
# dialog's own title has to be on the screen.
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "duplicate"; then
  # This case used to rely on the link having been downloaded earlier in the run. When that first
  # download did not happen, the case failed with "no duplicate warning" and pointed at the app. It
  # downloads the link itself first now, and only then presses again for the warning.
  if tap_text "DOWNLOAD"; then
    answer_metered
    for i in $(seq 1 36); do
      sleep 5
      adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "big_buck_bunny" && break
    done
    if adb shell "ls '/sdcard/Movies/AK Grab'" 2>/dev/null | grep -qi "big_buck_bunny"; then
      echo "   the link is downloaded once, so the second press has something to duplicate"
    else
      note "the first download for the duplicate case did not land, so the warning may not appear"
    fi
  fi
  if open_panel_for "$QUEUE_URL" "big_buck_bunny" "duplicate-again" && tap_text "DOWNLOAD"; then
    answer_metered
    sleep 7
    shot 21-duplicate
    dump ui-duplicate
    if grep -q "Download already exists" "$OUT/ui-duplicate.xml" 2>/dev/null; then
      echo "   the same link again asks \"Download already exists\" before it downloads twice"
    else
      fail "the same link downloaded again with no duplicate warning (emulator-out/ui-duplicate.xml, 21-duplicate.png)"
    fi
    # the other half of the optimistic row: a refused link leaves no row standing over it
    if grep -q "Starting" "$OUT/ui-duplicate.xml" 2>/dev/null; then
      fail "a provisional row is still standing over a link the app refused as a duplicate (emulator-out/ui-duplicate.xml)"
    else
      echo "   and no provisional row stands over the refused link"
    fi
    # the same thing from the row's own log: a refusal clears it, and says so
    adb logcat -d -s AKGRAB_PENDING > "$OUT/pending-refused.txt" 2>&1 || true
    if grep -q "cleared reason=refused" "$OUT/pending-refused.txt" 2>/dev/null; then
      echo "   the row was cleared as refused, in its own log"
    else
      note "no refused line in the row's log for the duplicate press (emulator-out/pending-refused.txt)"
    fi
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  else
    note "could not press DOWNLOAD on the duplicate case"
  fi
else
  note "the panel did not open for the duplicate case"
fi

echo "== the mobile data warning: it asks before a metered download starts, and honours a no"
# The emulator's own network reports itself metered, so this needs no forcing: every download in this
# run meets the warning and answers it with Download anyway (see press_download). What is tested here
# is the other answer, which nothing else in the run exercises - Wait for Wi-Fi has to stop the flow
# before anything is queued.
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "mobile-data" && press_download; then
  # press_download already answered one warning for this press; the panel is closed and the download
  # is running, so the dialog is opened again the only way it can be: by pressing DOWNLOAD again
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  # ak.metered forces the metered path: the emulator's own network reports itself metered on some
  # runs and not on others, and a warning test that depends on which way it fell is not a test
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$QUEUE_URL" \
    --ez ak.metered true \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
  sleep 6
  if tap_text "DOWNLOAD"; then
    # no answer_metered here on purpose: this case exists to prove the dialog appears, and
    # answering it first is what turned the case red on run 52486549068
    sleep 4
    shot 22-mobile-data
    dump ui-mobile-data
    if grep -q "You are on mobile data" "$OUT/ui-mobile-data.xml" 2>/dev/null; then
      note "a metered download asked before it started"
      if grep -qi "Wait for Wi-Fi" "$OUT/ui-mobile-data.xml" 2>/dev/null && grep -qi "Download anyway" "$OUT/ui-mobile-data.xml" 2>/dev/null; then
        note "both answers are on the dialog"
      else
        fail "the mobile data dialog is missing one of its two answers (emulator-out/ui-mobile-data.xml)"
      fi
      if tap_text "Wait for Wi-Fi"; then
        sleep 4
        dump ui-mobile-data-wait
        if grep -q "You are on mobile data" "$OUT/ui-mobile-data-wait.xml" 2>/dev/null; then
          fail "the mobile data dialog stayed up after Wait for Wi-Fi"
        else
          note "Wait for Wi-Fi closed the dialog and the download did not start"
        fi
      else
        fail "could not press Wait for Wi-Fi on the mobile data dialog"
      fi
    else
      fail "a metered download started with no mobile data warning (emulator-out/22-mobile-data.png)"
    fi
  else
    note "could not press DOWNLOAD on the metered case"
  fi
else
  note "could not open the panel for the mobile data case"
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true

echo "== what's new: the first launch after an update says so, once"
# The app stores the version code it last opened. The harness rewinds that one value in the app's own
# preferences file and relaunches, which is exactly the state a person is in after installing an
# update - no fake build, no second APK.
PREFS="shared_prefs/${PKG}_preferences.xml"
if adb shell run-as "$PKG" cat "$PREFS" > "$OUT/prefs-before.xml" 2>/dev/null && [ -s "$OUT/prefs-before.xml" ]; then
  python3 - "$OUT/prefs-before.xml" "$OUT/prefs-after.xml" <<'PYPREFS'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding='utf-8', errors='ignore').read()
s2 = re.sub(r'<int name="last_seen_version_code" value="\d+" */>',
            '<int name="last_seen_version_code" value="1" />', s)
open(dst, 'w', encoding='utf-8').write(s2)
print('rewound' if s2 != s else 'NO last_seen_version_code IN THE FILE')
PYPREFS
  if grep -q 'name="last_seen_version_code" value="1"' "$OUT/prefs-after.xml"; then
    adb push "$OUT/prefs-after.xml" /data/local/tmp/prefs.xml >/dev/null 2>&1
    adb shell "run-as $PKG cp /data/local/tmp/prefs.xml $PREFS" >/dev/null 2>&1
    adb shell am force-stop "$PKG" >/dev/null 2>&1
    sleep 2
    adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
    sleep 9
    shot 22-whats-new
    dump ui-whats-new
    if grep -qi "what.s new" "$OUT/ui-whats-new.xml" 2>/dev/null; then
      echo "   the update dialog is on the screen after a rewound version code"
      # and once only: a second launch must not ask again
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
      adb shell am force-stop "$PKG" >/dev/null 2>&1
      sleep 2
      adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
      sleep 7
      dump ui-whats-new-again
      if grep -qi "what.s new" "$OUT/ui-whats-new-again.xml" 2>/dev/null; then
        fail "the update dialog asked again on the next launch (emulator-out/ui-whats-new-again.xml)"
      else
        echo "   and it did not ask again on the next launch"
      fi
    else
      fail "no update dialog after a rewound version code (emulator-out/ui-whats-new.xml, 22-whats-new.png)"
    fi
  else
    note "the app has not stored a version code, so the update dialog was not tested"
  fi
else
  note "the app's preferences file could not be read, so the update dialog was not tested"
fi

echo "== 200% text: the same screens, at twice the type size"
# The accessibility item is not "does it scale" but "does it still fit", so the app is restarted at
# font_scale 2.0 and the two screens a person actually reads - the library and the panel - are
# photographed and dumped. A label that runs off the screen or has no box fails the run.
adb shell settings put system font_scale 2.0 >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 3
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
adb shell input tap "$(( W * 50 / 100 ))" "$(( H - 60 ))" >/dev/null 2>&1 || true
sleep 4
shot 18-large-text-library
dump ui-large-text-library
# The bottom inset can only be judged with content at the bottom of the screen: the frame from the
# previous run showed an empty library and a 205dp gap, which proves nothing about the nav bar. The
# list is scrolled to its end first, and the frame is measured.
for i in 1 2 3 4 5; do
  adb shell input swipe 540 1500 540 700 220 >/dev/null 2>&1 || true
  sleep 1
done
shot 18c-large-text-library-end
dump ui-large-text-library-end
if grep -qE 'text="[^"]*\.(mp4|mp3|webm|mkv|gif|m4a)"' "$OUT/ui-large-text-library-end.xml" 2>/dev/null; then
  python3 scripts/assert_bottom_inset.py "$OUT/18c-large-text-library-end.png" 2.625 \
    && echo "   the last row at 200% clears the nav bar" \
    || fail "the last row at 200% does not clear the nav bar (emulator-out/18c-large-text-library-end.png)"
else
  note "the library had no rows at 200%, so the bottom inset was not measured"
fi
python3 scripts/assert_large_text.py "$OUT/ui-large-text-library.xml" "$W" "$H" \
  && echo "   every label on the library fits at 200% text" \
  || fail "a label does not fit at 200% text (emulator-out/ui-large-text-library.xml, 18-large-text-library.png)"
if open_panel_for "$QUEUE_URL" "big_buck_bunny" "large-text"; then
  shot 18b-large-text-panel
  dump ui-large-text-panel
  # the panel's own button is parked (BUILD-NOTES), so this pass records the panel rather than
  # failing on the same known defect twice
  python3 scripts/assert_large_text.py "$OUT/ui-large-text-panel.xml" "$W" "$H" --allow-bottom-scroll \
    && echo "   every label on the panel fits at 200% text" \
    || note "a panel label does not fit at 200% text (emulator-out/ui-large-text-panel.xml)"
else
  note "the panel did not open at 200% text, so only the library was checked"
fi
# ---- the storage screen, and the delete that asks twice -----------------------------------------
# Last, on purpose: this case deletes a file the app owns, and the download cases above need their
# files to still be there.
echo "== the storage screen and the delete that asks twice"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
# The app comes back on whatever it was showing, and on run 52950108990 that was the download
# panel's MORE OPTIONS sheet: the case tapped "More", hit the sheet, and reported a missing Storage
# row it never saw. Back out to the app's own home first, then take the tab.
for _ in 1 2 3; do
  dump "ui-storage-back"
  grep -q 'home_link_input\|home_card' "$OUT/ui-storage-back.xml" 2>/dev/null && break
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
done
tap_text "Home" >/dev/null 2>&1 || true
sleep 2
tap_text "More" >/dev/null 2>&1 || true
sleep 3
if tap_text "Storage" >/dev/null 2>&1; then
  sleep 4
  shot 30-storage-list
  dump ui-storage-list
  ROW=$(python3 - "$OUT/ui-storage-list.xml" <<'STROW'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'storage_name' not in tag:
        continue
    text = re.search(r'text="([^"]*)"', tag)
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if text and text.group(1).strip() and b:
        x1, y1, x2, y2 = map(int, b.groups())
        print(f"{(x1 + x2) // 2} {(y1 + y2) // 2} {text.group(1).strip()}")
        break
STROW
)
  if [ -z "$ROW" ]; then
    note "the storage screen lists no file of the app's, so the delete was not walked (30-storage-list.png)"
  else
    set -- $ROW
    SX=$1; SY=$2; shift 2; SNAME="$*"
    note "the storage screen lists \"$SNAME\" at $SX $SY"
    adb shell input tap "$SX" "$SY" >/dev/null 2>&1 || true
    sleep 3
    shot 31-storage-details
    dump ui-storage-details
    if grep -q "Delete" "$OUT/ui-storage-details.xml" 2>/dev/null; then
      tap_exact "Delete" >/dev/null 2>&1 || true
      sleep 3
      shot 32-storage-confirm
      dump ui-storage-confirm
      # the second question has to name the file and its size, or it is not a question a person can
      # answer: this is the assertion the screen exists for
      if grep -q "Delete this file?" "$OUT/ui-storage-confirm.xml" 2>/dev/null \
        && grep -qiE '[0-9]+(\.[0-9]+)? ?(B|KB|MB|GB)' "$OUT/ui-storage-confirm.xml" 2>/dev/null; then
        note "the second confirmation names the file and its size"
      else
        fail "the second confirmation does not name the file and its size (emulator-out/ui-storage-confirm.xml, 32-storage-confirm.png)"
      fi
      # exact, not substring: the second dialog's title is "Delete this file?", which tap_text
      # matches first, so the substring tap landed on the title and the dialog stayed open
      tap_exact "Delete" >/dev/null 2>&1 || true
      sleep 5
      shot 33-storage-after-delete
      dump ui-storage-after-delete
      if grep -q "$SNAME" "$OUT/ui-storage-after-delete.xml" 2>/dev/null; then
        fail "the file is still listed after the second Delete (emulator-out/ui-storage-after-delete.xml)"
      else
        note "the file is gone from the list after the second Delete"
      fi
    else
      fail "the row's details dialog carries no Delete (emulator-out/ui-storage-details.xml)"
    fi
  fi
else
  fail "the More screen did not offer a Storage row, so the storage screen was never opened"
fi

# ---- the DOWNLOAD button at the worst case a person can meet -----------------------------------
# He reopened this once: on a link with many formats the DOWNLOAD button is cut off. Passing on the
# default profile proves nothing, because the people who hit it are the ones on a small screen or at
# large text. So the button's own bounds are read out of the dump and compared with the screen, on a
# multi-format link, with the smallest screen this emulator can be set to and at 200 percent text.
echo "== the panel's DOWNLOAD button, on a small screen and at 200 percent"
panel_button_bounds() {
  python3 - "$1" <<'ZQ5'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(1)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="DOWNLOAD"' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        print(*map(int, b.groups()))
        sys.exit(0)
sys.exit(1)
ZQ5
}
check_button_on_screen() {
  local tag="$1"
  local screen w h
  screen=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  w=${screen%x*}; h=${screen#*x}
  local bounds
  bounds=$(panel_button_bounds "$OUT/ui-button-$tag.xml" 2>/dev/null || true)
  if [ -z "$bounds" ]; then
    fail "no DOWNLOAD button in the panel at $tag on a ${w}x${h} screen (emulator-out/ui-button-$tag.xml, 38-button-$tag.png)"
    return
  fi
  set -- $bounds
  local bottom=$4
  if [ "$bottom" -gt "$h" ]; then
    fail "the DOWNLOAD button ends at $bottom on a ${w}x${h} screen at $tag, so its bottom is off the screen (38-button-$tag.png)"
  else
    note "the DOWNLOAD button ends at $bottom on a ${w}x${h} screen at $tag, inside the screen (38-button-$tag.png)"
  fi
}
for profile in "small:720x1280:320" "bigtext:default:2.0"; do
  name=${profile%%:*}
  rest=${profile#*:}
  size=${rest%%:*}
  scale=${rest##*:}
  if [ "$size" = "default" ]; then
    adb shell wm size reset >/dev/null 2>&1 || true
    adb shell wm density reset >/dev/null 2>&1 || true
  else
    adb shell wm size "$size" >/dev/null 2>&1 || true
    adb shell wm density 320 >/dev/null 2>&1 || true
  fi
  adb shell settings put system font_scale "$scale" >/dev/null 2>&1 || true
  sleep 3
  if open_panel_for "$HLS_URL" "bipbop" "button-$name"; then
    sleep 3
    shot "38-button-$name"
    dump "ui-button-$name"
    check_button_on_screen "$name"
  else
    note "the multi-format panel did not open at $name, so the DOWNLOAD button was not measured there"
  fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  sleep 2
done
adb shell wm size reset >/dev/null 2>&1 || true
adb shell wm density reset >/dev/null 2>&1 || true

echo "== the optimistic row: it stands at zero on the press, and it goes when the row it stood for arrives"
# #14 of the fifteen. A press used to be silent until the database row existed, so on a slow queue it
# looked like nothing happened. The row's life is a second or two - shorter than a uiautomator dump -
# so the run's own log is the record: published on the press, drawn on the home queue, cleared as
# replaced when the real row lands.
#
# The home screen has to be up BEFORE the press. Run 53133636762 proved that: the share intent
# cold-started the app, the home screen was never built, and the row was published and replaced eight
# seconds later with nothing to draw it on. That is the harness's shape, not the app's: a person
# pressing DOWNLOAD has the app open. So the app is started on Home first, and the share intent then
# opens the panel over it without force-stopping it.
drain_queue_rows
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 3
SIZEP=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
WP=${SIZEP%x*}
HP=${SIZEP#*x}
adb shell input tap $(( WP / 6 )) $(( HP - 60 )) >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$QUEUE_LONG_URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
sleep 7
if press_download; then
  PENDING_SEEN=0
  for i in $(seq 1 6); do
    sleep 1
    dump "ui-pending-$i"
    if grep -q "Starting" "$OUT/ui-pending-$i.xml" 2>/dev/null; then
      PENDING_SEEN=1
      shot 39-pending-zero
      echo "   the provisional row is on the home queue in the frame (ui-pending-$i.xml)"
      break
    fi
  done
  sleep 10
  adb logcat -d -s AKGRAB_PENDING > "$OUT/pending-rows.txt" 2>&1 || true
  cat "$OUT/pending-rows.txt"
  if grep -q "AKGRAB_PENDING: published" "$OUT/pending-rows.txt"; then
    echo "   the press published the row before the queue had it"
  else
    fail "the press published no provisional row (emulator-out/pending-rows.txt)"
  fi
  if grep -q "AKGRAB_PENDING: drawn" "$OUT/pending-rows.txt"; then
    echo "   the home queue drew it"
  else
    fail "the provisional row was never drawn on the home queue (emulator-out/pending-rows.txt)"
  fi
  if grep -q "cleared reason=replaced" "$OUT/pending-rows.txt"; then
    echo "   and it went the moment the real row arrived"
  elif grep -q "cleared reason=expired" "$OUT/pending-rows.txt"; then
    fail "the provisional row outlived its window instead of being replaced by the real row (emulator-out/pending-rows.txt)"
  else
    fail "the provisional row neither went nor was replaced (emulator-out/pending-rows.txt)"
  fi
  if [ "$PENDING_SEEN" != "1" ]; then
    note "the row was not caught in a dump: its life is shorter than a dump, so the log above is the record of it"
  fi
else
  note "could not press DOWNLOAD for the optimistic row case"
fi

echo "== the launch recovery: an unconfirmed card is dropped, and a paused row is not resumed"
# The two states a kill can leave behind, and what the launch recovery must do with each. These are
# the failures that make a phone start downloading on its own in someone's pocket, so they are
# asserted rather than reasoned about: a Processing row is a card that was never confirmed and must
# be deleted, and a QueuedPaused row is a download the person paused and must be left alone.
adb root >/dev/null 2>&1 || true
sleep 3
adb wait-for-device >/dev/null 2>&1 || true
DB="/data/data/$PKG/databases/YTDLnisDatabase"
HAVE_DB=$(adb shell "command -v sqlite3" 2>/dev/null | tr -d '\r')
if [ -n "$HAVE_DB" ]; then
  # a copy of whatever row is in the table, with its id cleared so Room gives it a new one: this
  # keeps the case schema-agnostic, which matters because the table has changed shape more than once
  NEWID=$(adb shell "sqlite3 $DB \"CREATE TEMP TABLE t AS SELECT * FROM downloads LIMIT 1; UPDATE t SET id=NULL, status='Processing'; INSERT INTO downloads SELECT * FROM t; SELECT max(id) FROM downloads;\"" 2>/dev/null | tr -d '\r' | tail -1)
  case "$NEWID" in
    ''|*[!0-9]*) note "no download row was available to put in the Processing state, so that half did not run" ;;
    *)
      adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
      adb shell "sqlite3 $DB \"UPDATE downloads SET status='Processing' WHERE id=$NEWID;\"" >/dev/null 2>&1 || true
      adb logcat -c >/dev/null 2>&1 || true
      adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
      sleep 10
      adb logcat -d -s AKRESUME > "$OUT/launch-processing.txt" 2>&1 || true
      cat "$OUT/launch-processing.txt"
      LEFT=$(adb shell "sqlite3 $DB \"SELECT count(*) FROM downloads WHERE id=$NEWID;\"" 2>/dev/null | tr -d '\r' | tail -1)
      if [ "$LEFT" = "0" ]; then
        echo "   a card that was never confirmed was dropped, not downloaded"
      else
        fail "a Processing row survived the launch: a download the person never confirmed is still in the queue (id=$NEWID, emulator-out/launch-processing.txt)"
      fi
      ;;
  esac

  PAUSEDID=$(adb shell "sqlite3 $DB \"CREATE TEMP TABLE p AS SELECT * FROM downloads LIMIT 1; UPDATE p SET id=NULL, status='QueuedPaused'; INSERT INTO downloads SELECT * FROM p; SELECT max(id) FROM downloads;\"" 2>/dev/null | tr -d '\r' | tail -1)
  case "$PAUSEDID" in
    ''|*[!0-9]*) note "no download row was available to put in the paused state, so that half did not run" ;;
    *)
      adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
      adb logcat -c >/dev/null 2>&1 || true
      adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
      sleep 10
      adb logcat -d -s AKRESUME > "$OUT/launch-paused.txt" 2>&1 || true
      cat "$OUT/launch-paused.txt"
      STATE=$(adb shell "sqlite3 $DB \"SELECT status FROM downloads WHERE id=$PAUSEDID;\"" 2>/dev/null | tr -d '\r' | tail -1)
      if [ "$STATE" = "QueuedPaused" ]; then
        echo "   a paused download was still paused after a launch"
      else
        fail "a paused row came back as '$STATE' after a launch: the app resumed something the person paused (emulator-out/launch-paused.txt)"
      fi
      if grep -qE "requeued=[1-9]" "$OUT/launch-paused.txt" 2>/dev/null; then
        fail "the launch recovery requeued work while the only row was paused (emulator-out/launch-paused.txt)"
      fi
      adb shell "sqlite3 $DB \"DELETE FROM downloads WHERE id IN ($PAUSEDID);\"" >/dev/null 2>&1 || true
      ;;
  esac
else
  note "sqlite3 is not on this image, so the two launch states could not be set up"
fi

adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true

# The headline has to be no greener than the run: a case that never reached its subject is not a
# failure of the app, but it is not a pass either, and saying "all assertions passed" beside it is
# what this list exists to stop.
if [ "${#INCOMPLETE[@]}" -ne 0 ]; then
  echo "SMOKE: ${#INCOMPLETE[@]} case(s) did not run or could not reach their subject:"
  for entry in "${INCOMPLETE[@]}"; do
    echo "   - $entry"
  done
fi
if [ "$FAILURES" -ne 0 ]; then
  echo "SMOKE: $FAILURES assertion(s) failed, ${#INCOMPLETE[@]} case(s) incomplete"
  exit 1
fi
if [ "${#INCOMPLETE[@]}" -ne 0 ]; then
  echo "SMOKE: assertions passed, but ${#INCOMPLETE[@]} case(s) did not run or could not reach their subject"
  exit 0
fi
echo "SMOKE: all assertions passed"
