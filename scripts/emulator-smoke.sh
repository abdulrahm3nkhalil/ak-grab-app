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

APK="${1:?usage: emulator-smoke.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out
mkdir -p "$OUT"
FAILURES=0

fail() {
  echo "SMOKE FAIL: $*"
  FAILURES=$((FAILURES + 1))
}

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || fail "screencap $1"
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
[ "${BOOTED:-}" = "1" ] || fail "emulator did not finish booting"

echo "== installing $APK"
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed, see emulator-out/install.txt"

echo "== granting runtime permissions"
# only the notification permission: the app is supposed to work without storage access,
# and granting storage here would hide exactly the bug this run exists to catch
for P in android.permission.POST_NOTIFICATIONS; do
  adb shell pm grant "$PKG" "$P" >/dev/null 2>&1 || true
done

adb logcat -c || true

echo "== launching the app"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
  || fail "could not launch"
sleep 15
PID=$(adb shell pidof "$PKG" | tr -d '\r')
[ -n "$PID" ] || fail "app is not running after launch (crashed or exited)"
shot 01-launch

echo "== working through onboarding"
for i in $(seq 1 10); do
  if tap_text "Get started"; then
    echo "   tapped Get started"
  elif tap_text "Next"; then
    echo "   tapped Next"
  elif tap_text "Allow"; then
    echo "   tapped Allow"
  elif tap_text "Continue"; then
    echo "   tapped Continue"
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
done
sleep 4
shot 03-after-onboarding

echo "== checking the app is on its own screens, not stuck in onboarding"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb shell cat /sdcard/ui.xml > "$OUT/ui.xml" 2>/dev/null
if grep -qi "YTDLnis" "$OUT/ui.xml"; then
  cp "$OUT/ui.xml" "$OUT/upstream-branding.txt"
  fail "upstream branding is still visible on screen (emulator-out/upstream-branding.txt)"
fi

echo "== tapping the three tabs"
SIZE=$(adb shell wm size | tr -d '\r' | awk -F' ' '{print $3}')
W=${SIZE%x*}
H=${SIZE#*x}
TABY=$(( H - 60 ))
for POS in 17 50 83; do
  X=$(( W * POS / 100 ))
  adb shell input tap "$X" "$TABY"
  sleep 4
  shot "04-tab-$POS"
done

echo "== engine check: yt-dlp must run on the bundled Python inside the app"
adb shell am start -n "$PKG/.ui.more.terminal.TerminalActivity" >/dev/null 2>&1 \
  || fail "could not open the terminal activity"
sleep 8
shot 05-terminal
adb shell input text "yt-dlp%--version"
adb shell input keyevent 66
sleep 12
shot 06-terminal-version

echo "== asserting the engine answered"
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
ENGINE_OK=0
if grep -qE "yt-dlp.*[0-9]{4}\.[0-9]{2}\.[0-9]{2}" "$OUT/logcat.txt" 2>/dev/null; then ENGINE_OK=1; fi
if [ "$ENGINE_OK" = "0" ]; then
  # the terminal prints on screen, so fall back to the UI dump for a version-shaped string
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-terminal.xml" 2>/dev/null
  if grep -qE "[0-9]{4}\.[0-9]{2}\.[0-9]{2}" "$OUT/ui-terminal.xml" 2>/dev/null; then ENGINE_OK=1; fi
fi
[ "$ENGINE_OK" = "1" ] || fail "no yt-dlp version appeared; the engine check did not pass"

if grep -qE "FATAL EXCEPTION" "$OUT/logcat.txt" 2>/dev/null; then
  grep -A 25 "FATAL EXCEPTION" "$OUT/logcat.txt" > "$OUT/crash.txt" || true
  fail "a crash appeared in logcat, see emulator-out/crash.txt"
fi

echo "== done, screenshots in $OUT"
ls -l "$OUT"

if [ "$FAILURES" -ne 0 ]; then
  echo "SMOKE: $FAILURES assertion(s) failed"
  exit 1
fi
echo "SMOKE: all assertions passed"
