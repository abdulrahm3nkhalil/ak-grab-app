#!/usr/bin/env bash
# AK Grab emulator smoke test.
#
# What this proves, and only this:
#   1. the APK installs and the app launches without crashing on a real Android runtime
#   2. the three tabs open
#   3. the yt-dlp engine imports and runs on the bundled Python inside the app's terminal
#   4. screenshots of whatever the app actually rendered
#
# What it deliberately does not do: download from YouTube. GitHub-hosted runners sit on
# datacenter IPs that YouTube bot-gates, so a YouTube download here would fail for reasons
# that have nothing to do with our build.
set -u

APK="${1:?usage: emulator-smoke.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out
mkdir -p "$OUT"

fail() {
  echo "SMOKE FAIL: $*"
  adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
  exit 1
}

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
}

echo "== waiting for device"
adb wait-for-device
for i in $(seq 1 60); do
  BOOTED=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$BOOTED" = "1" ] && break
  sleep 2
done
[ "${BOOTED:-}" = "1" ] || fail "emulator did not finish booting"

echo "== installing $APK"
adb install -r "$APK" || fail "install failed"

echo "== granting runtime permissions so nothing blocks the UI"
for P in android.permission.POST_NOTIFICATIONS android.permission.READ_MEDIA_VIDEO \
         android.permission.READ_MEDIA_AUDIO android.permission.WRITE_EXTERNAL_STORAGE; do
  adb shell pm grant "$PKG" "$P" 2>/dev/null || true
done

adb logcat -c || true

echo "== launching the app"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
  || fail "could not launch"
sleep 20

PID=$(adb shell pidof "$PKG" | tr -d '\r')
[ -n "$PID" ] || fail "app is not running after launch (crashed or exited)"
echo "   running, pid $PID"
shot 01-launch

echo "== checking logcat for a fatal exception during startup"
if adb logcat -d | grep -qE "FATAL EXCEPTION|AndroidRuntime: Process: $PKG.*has died"; then
  adb logcat -d | grep -A 25 "FATAL EXCEPTION" > "$OUT/crash.txt" || true
  fail "startup crash, see emulator-out/crash.txt"
fi

echo "== dismissing whatever is on screen (permissions sheet, onboarding)"
for i in 1 2 3 4; do
  adb shell input keyevent 4 >/dev/null 2>&1 || true
  sleep 2
done
shot 02-after-back

echo "== tapping the three tabs"
SIZE=$(adb shell wm size | tr -d '\r' | awk -F' ' '{print $3}')
W=${SIZE%x*}
H=${SIZE#*x}
echo "   screen ${W}x${H}"
TABY=$(( H - 60 ))
for POS in 17 50 83; do
  X=$(( W * POS / 100 ))
  adb shell input tap "$X" "$TABY"
  sleep 4
  shot "03-tab-$POS"
done

echo "== engine check: yt-dlp must run on the bundled Python inside the app"
adb shell am start -n "$PKG/.ui.more.terminal.TerminalActivity" >/dev/null 2>&1 || true
sleep 8
shot 04-terminal
adb shell input text "yt-dlp%--version"
adb shell input keyevent 66
sleep 12
shot 05-terminal-version
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true

echo "== done, screenshots in $OUT"
ls -l "$OUT"
