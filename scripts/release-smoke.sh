#!/usr/bin/env bash
# AK Grab release smoke: the release variant, on a real Android runtime.
#
# The debug build has been the only thing these runs ever installed, so everything R8 does to the
# release build - renamed classes, stripped attributes, the reflection the engine loads through - was
# unproven. This script installs the release APK and asks the questions the debug smoke cannot:
#
#   1. it installs and launches without crashing
#   2. onboarding completes and the app reaches its own screens
#   3. the bundled engine still resolves and answers (the app's own AKGRAB_ENGINE_VERSION line)
#   4. a download runs to a file on disk
#   5. no fatal exception anywhere in the run
#
# It deliberately uses none of the ak.* launch extras: they exist only in the debug source set, and a
# release build ignores them. A case that needs one is a case this script does not run.
set -u

adb() { command timeout 90 adb "$@"; }

APK="${1:?usage: release-smoke.sh <release apk path>}"
PKG=com.ak.grab
OUT=emulator-out-release
mkdir -p "$OUT"
FAILURES=0

fail() { echo "SMOKE FAIL: $*"; FAILURES=$((FAILURES + 1)); }
note() { echo "NOTE: $*"; echo "$*" >> "$OUT/notes.txt"; }

shot() {
  local tries=0
  while [ "$tries" -lt 3 ]; do
    tries=$((tries + 1))
    adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
    if head -c 8 "$OUT/$1.png" 2>/dev/null | od -An -tx1 | tr -d ' \n' | grep -qi '^89504e470d0a1a0a'; then
      return 0
    fi
    sleep 1
  done
  fail "screencap $1 produced no png after 3 tries"
}

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true
}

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
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = (text.group(1) if text else '') + ' ' + (desc.group(1) if desc else '')
    if pat.lower() in label.lower():
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
)
  [ -n "$bounds" ] || return 1
  adb shell input tap $bounds
  return 0
}

press_lowest_download() {
  # The panel's DOWNLOAD opens the download sheet and the sheet has its own DOWNLOAD, which sits below
  # the fold until the sheet is scrolled - and its label is not always in the accessibility dump. A
  # run that waited for the word DOWNLOAD called a working sheet broken. The lowest DOWNLOAD on screen
  # is the one that starts the download; the sheet is nudged up between attempts.
  local label="$1" attempt bounds
  for attempt in $(seq 1 15); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-$label-$attempt.xml" 2>/dev/null
    bounds=$(python3 - "$OUT/ui-$label-$attempt.xml" <<'ZL4'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text or 'DOWNLOAD' not in text.group(1).upper():
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    if best is None or y1 > best[1]:
        best = (x1, y1, x2, y2)
if best:
    x1, y1, x2, y2 = best
    print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
ZL4
)
    if [ -n "$bounds" ]; then
      adb shell input tap $bounds >/dev/null 2>&1
      echo "   pressed DOWNLOAD at $bounds (attempt $attempt)"
      return 0
    fi
    adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
    sleep 5
  done
  return 1
}

echo "== the release APK"
ls -l "$APK"
sha256sum "$APK" | tee "$OUT/apk-sha256.txt"
adb shell getprop ro.build.version.sdk | tr -d '\r' | tee "$OUT/sdk.txt"
adb shell getprop ro.product.cpu.abilist | tr -d '\r' | tee "$OUT/abilist.txt"

echo "== install"
adb uninstall "$PKG" >/dev/null 2>&1 || true
INSTALL=$(adb install -r "$APK" 2>&1)
echo "$INSTALL" | tee "$OUT/install.txt"
if echo "$INSTALL" | grep -q "Success"; then
  echo "   installed"
else
  fail "the release APK would not install: $(echo "$INSTALL" | tail -2 | tr '\n' ' ')"
fi
adb shell dumpsys package "$PKG" | grep -E "versionName|flags=" | head -3 | tee "$OUT/package.txt"

echo "== launch"
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
shot 01-launch

echo "== onboarding"
# The platform's notification prompt is granted here, not tapped through. On the first release run the
# loop answered it eleven times and never reached the app: the dump kept showing the prompt, the tap
# kept landing somewhere else, and a stale dump is indistinguishable from a live one. The prompt is
# Android's, not the app's - the app's own pages are what this smoke is about.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell dumpsys package "$PKG" 2>/dev/null | grep -i "POST_NOTIFICATIONS" | head -2 | tee "$OUT/notif-grant.txt" || true
for i in $(seq 1 12); do
  dump "02-onboarding-$i"
  if tap_text "Get started"; then echo "   tapped Get started"
  elif tap_text "Continue"; then echo "   tapped Continue"
  elif tap_text "Next"; then echo "   tapped Next"
  elif tap_text "Allow"; then echo "   tapped Allow"
  elif tap_text "Done"; then echo "   tapped Done"
  elif tap_text "Finish"; then echo "   tapped Finish"
  else
    echo "   nothing left to tap"
    break
  fi
  sleep 4
done
sleep 3
shot 03-after-onboarding
dump 03-after-onboarding
if grep -q "package=\"$PKG\"" "$OUT/03-after-onboarding.xml" 2>/dev/null; then
  echo "   the app is on its own screens"
else
  fail "after onboarding the app was not on screen (emulator-out/03-after-onboarding.xml)"
fi

echo "== the engine's own log line, where the build still has one"
# The app writes AKGRAB_ENGINE_VERSION when it resolves yt-dlp, but a release build has no Log.i: the
# standard proguard-android-optimize.txt assumes android.util.Log.i is side-effect free and removes
# it. So this is recorded, not asserted. The assertion on the engine is the download below - a file
# on disk is python, yt-dlp and ffmpeg all having run.
adb logcat -d -s AKGrabEngine AKENGINE > "$OUT/engine-log.txt" 2>/dev/null || true
if grep -qE "AKGRAB_ENGINE_VERSION=" "$OUT/engine-log.txt" 2>/dev/null; then
  grep -E "AKGRAB_ENGINE_VERSION=" "$OUT/engine-log.txt" | tail -1 | tee "$OUT/engine-version.txt"
  note "the engine logged its version in this build"
else
  note "no engine version line: this build strips Log.i (proguard-android-optimize.txt), so the download below is what proves the engine ran"
fi

echo "== a download, from a link to a file on disk"
URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
PRESSED=0
if press_lowest_download "04-panel"; then
  PRESSED=1
  shot 04-share-panel
fi
[ "$PRESSED" = "1" ] || fail "the release build never offered DOWNLOAD for a direct media link (emulator-out/04-panel-*.xml)"

LANDED=0
if [ "$PRESSED" = "1" ]; then
  for i in $(seq 1 30); do
    sleep 5
    adb shell "ls -l '/sdcard/Movies/AK Grab'" > "$OUT/files-$i.txt" 2>/dev/null || true
    if grep -qi "big" "$OUT/files-$i.txt" 2>/dev/null; then LANDED=1; break; fi
  done
fi
if [ "$LANDED" = "1" ]; then
  echo "   the file landed (poll $i):"
  grep -i "big" "$OUT/files-$i.txt" | tee "$OUT/file-landed.txt"
else
  fail "no file arrived in Movies/AK Grab after the press (emulator-out/files-*.txt)"
fi
sleep 2
shot 05-after-download
dump 05-after-download

echo "== the log, for a crash"
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
if grep -qE "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null; then
  grep -A 25 "FATAL EXCEPTION" "$OUT/logcat.txt" | head -40 > "$OUT/crash.txt" || true
  fail "the release build threw a fatal exception (emulator-out/crash.txt)"
else
  echo "   no fatal exception"
fi

echo "== verdict"
if [ "$FAILURES" = "0" ]; then
  echo "release smoke: all assertions passed"
  exit 0
fi
echo "release smoke: $FAILURES failure(s)"
exit 1
