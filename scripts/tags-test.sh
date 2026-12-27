#!/usr/bin/env bash
# Runs the tags instrumented test on the emulator the workflow already booted: serves the sample
# file, installs the app and its test APK, and runs the class. The verdict is the instrumentation
# output's own "OK (" line - `am instrument` exits 0 even when a test fails.
#
# The whole flow lives here rather than in the workflow's script block because the emulator action
# runs each line of that block in its own shell: a variable set on one line is gone on the next, and
# a run that does everything inline fails on an empty $APP before it reaches the emulator.
set -u

APP="${1:?usage: tags-test.sh <app apk> <androidTest apk>}"
TEST="${2:?usage: tags-test.sh <app apk> <androidTest apk>}"
PKG=com.ak.grab
OUT=emulator-out-tags-test
PORT=8766

mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
note() { echo "$*"; }

[ -f "$APP" ] || { echo "::error::no app APK at $APP"; exit 1; }
[ -f "$TEST" ] || { echo "::error::no androidTest APK at $TEST"; exit 1; }
note "== app: $APP"
note "== test: $TEST"

note "== the file the test downloads"
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=3" -c:a aac -b:a 64k \
  "$OUT/tag-test.m4a" || { echo "::error::could not make the sample file"; exit 1; }
( cd "$OUT" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SRV=$!
sleep 2
if ! curl -sf "http://127.0.0.1:$PORT/tag-test.m4a" -o /dev/null; then
  echo "::error::the test server is not answering on $PORT"
  kill $SRV 2>/dev/null || true
  exit 1
fi

note "== install"
adb install -r -t "$APP" || { echo "::error::the app did not install"; kill $SRV 2>/dev/null; exit 1; }
adb install -r -t "$TEST" || { echo "::error::the test APK did not install"; kill $SRV 2>/dev/null; exit 1; }
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true

note "== the test"
# no 90-second wrapper here: the instrumentation runs for minutes, and the first attempt was killed
# by the adb() timeout mid-test, which is why its output stops at the first status line
timeout 900 adb shell am instrument -w -r \
  -e class com.ak.grab.TagsFlowTest \
  -e url "http://10.0.2.2:$PORT/tag-test.m4a" \
  "$PKG.test/androidx.test.runner.AndroidJUnitRunner" | tee "$OUT/instrument.txt"

kill $SRV 2>/dev/null || true

# A test that fails on "no audio landed" has to say where the download went, not only that it did
# not arrive: the app's own log, anything new anywhere on the disk, and the state of its job.
note "== what the app logged"
adb shell "logcat -d -v time" 2>/dev/null | grep -iE 'akgrab|akengine|ytdlp|workmanager|wm-|downloadworker|runtimemanager' > "$OUT/app-log.txt" 2>&1 || true
tail -40 "$OUT/app-log.txt"
note "== what is new on the disk"
adb shell "find /sdcard -newermt '-20 minutes' -type f" 2>/dev/null | head -40 > "$OUT/disk.txt" 2>&1 || true
cat "$OUT/disk.txt"
note "== the app's job"
adb shell "dumpsys jobscheduler" 2>/dev/null | grep -i -A6 'com.ak.grab' | head -40 > "$OUT/jobs.txt" 2>&1 || true
head -20 "$OUT/jobs.txt"

if grep -q "OK (" "$OUT/instrument.txt"; then
  note "== PASS: the tags are in the file the app wrote"
  exit 0
fi
echo "::error::the tags test failed"
exit 1
