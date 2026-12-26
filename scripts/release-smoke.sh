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
for i in $(seq 1 12); do
  dump "02-onboarding-$i"
  # the notification prompt sits over the page and swallows taps until it is answered
  if grep -q "to send you notifications" "$OUT/02-onboarding-$i.xml" 2>/dev/null; then
    tap_text "Allow" && echo "   answered the notification prompt"
    sleep 2
    continue
  fi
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

echo "== the engine: the app resolves python and yt-dlp through its own code"
# The version line is the app's own: it is written by the code a download runs through, so a renamed
# or stripped class on that path fails here and nowhere else.
ENGINE_OK=0
for i in $(seq 1 12); do
  sleep 5
  adb logcat -d -s AKGrabEngine AKENGINE > "$OUT/engine-log.txt" 2>/dev/null || true
  if grep -qE "AKGRAB_ENGINE_VERSION=[0-9]{4}\.[0-9]{2}\.[0-9]{2}" "$OUT/engine-log.txt" 2>/dev/null; then
    ENGINE_OK=1
    grep -E "AKGRAB_ENGINE_VERSION=" "$OUT/engine-log.txt" | tail -1 | tee "$OUT/engine-version.txt"
    break
  fi
  if grep -qE "AKGRAB_ENGINE_ERROR=" "$OUT/engine-log.txt" 2>/dev/null; then
    grep -E "AKGRAB_ENGINE_ERROR=" "$OUT/engine-log.txt" | tail -1 | tee "$OUT/engine-error.txt"
    break
  fi
done
[ "$ENGINE_OK" = "1" ] || fail "the release build did not log an engine version (emulator-out/engine-log.txt)"

echo "== a download, from a link to a file on disk"
URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"
adb shell rm -rf "/sdcard/Movies/AK Grab" >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
PRESSED=0
for i in $(seq 1 10); do
  sleep 4
  dump "04-panel-$i"
  if grep -q 'text="DOWNLOAD"' "$OUT/04-panel-$i.xml" 2>/dev/null; then
    shot 04-share-panel
    if tap_text "DOWNLOAD"; then PRESSED=1; echo "   pressed DOWNLOAD (pass $i)"; break; fi
  fi
done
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
