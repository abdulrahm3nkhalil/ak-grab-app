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


# The button's bounds out of a dump, or nothing. The release build's panel is the same layout as the
# debug one, and the button is in every dump at [42,1827][1038,1920] while the sheet is still rising
# and at [42,1802][1038,1866] once it has settled. A tap at the centre of the rising bounds lands in
# the gesture strip at the very bottom of the screen, where the system takes it: the press that
# "never offered DOWNLOAD" was a press on the wrong pixel, not a missing button.
download_bounds() {
  python3 - "$1" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'bottomsheet_download_button' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        print(' '.join(b.groups()))
    break
PYX
}

# Press DOWNLOAD where a thumb would: inside the button, above its lower edge, and only once two
# dumps in a row agree that it has stopped moving.
press_download() {
  local prev="" cur="" i
  for i in $(seq 1 8); do
    sleep 2
    dump "04-settle-$i"
    cur=$(download_bounds "$OUT/04-settle-$i.xml")
    if [ -n "$cur" ] && [ "$cur" = "$prev" ]; then
      set -- $cur
      local x=$(( ($1 + $3) / 2 ))
      local y=$(( $2 + ($4 - $2) / 3 ))
      echo "   DOWNLOAD sits at [$1,$2][$3,$4]; pressing its upper third at $x $y"
      adb shell input tap $x $y
      return 0
    fi
    prev="$cur"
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
# The gate serves its own file. It used to download Big Buck Bunny from test-videos.co.uk, so a gate
# that decides whether a release ships depended on somebody else's website being up: run 53079541234
# pressed DOWNLOAD and polled for two and a half minutes with no file, and nothing in the artifact
# could tell a slow site from a broken build. The same download, from this run's own server, answers
# only the question the gate is asking.
if ! command -v ffmpeg >/dev/null 2>&1; then
  # run 53099927611's fixture was never made: ffmpeg was not on the runner and the install's output
  # went to /dev/null, so the gate failed with "the fixture server did not answer" and nothing said
  # why. The install is on the record now.
  ( sudo apt-get update -qq && sudo apt-get install -y ffmpeg ) > "$OUT/ffmpeg-install.txt" 2>&1 || true
fi
command -v ffmpeg >/dev/null 2>&1 || fail "ffmpeg is not on the runner, so the fixture could not be made (emulator-out/ffmpeg-install.txt)"
FIXTURE_DIR=$(mktemp -d)
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=320x240:rate=15" -f lavfi -i "sine=frequency=440:sample_rate=44100" \
  -t 8 -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac -movflags +faststart \
  "$FIXTURE_DIR/big_buck_bunny_360_10s.mp4" > "$OUT/fixture.txt" 2>&1 || true
# the log path has to be absolute: this redirect happens after the cd, so a relative path resolved
# inside the fixture directory and the redirect failed with "No such file or directory", which killed
# the server before it started - run 53109436103 then reported the fixture unanswered and the press
# without a file, neither of which was the app
FIXTURE_LOG="$PWD/$OUT/fixture-server.log"
( cd "$FIXTURE_DIR" && python3 -m http.server 8767 > "$FIXTURE_LOG" 2>&1 & )
sleep 2
URL="http://10.0.2.2:8767/big_buck_bunny_360_10s.mp4"
# 10.0.2.2 is the emulator's name for this host, not an address the host can reach: the check has to
# ask 127.0.0.1, which is the same server
if curl -sf "http://127.0.0.1:8767/big_buck_bunny_360_10s.mp4" -o /dev/null; then
  echo "   the fixture answers at $URL"
else
  fail "the fixture server did not answer at $URL ($OUT/fixture-server.log)"
fi
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$URL" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
PRESSED=0
for i in $(seq 1 10); do
  sleep 4
  dump "04-panel-$i"
  # a frame on every pass, not only the one that succeeds: the failure that says the release build
  # "never offered DOWNLOAD" kept ten dumps and no picture, so whether the button was absent or
  # merely below the fold could not be decided from the artifact
  shot "04-panel-$i"
  if grep -q 'text="DOWNLOAD"' "$OUT/04-panel-$i.xml" 2>/dev/null; then
    shot 04-share-panel
    if press_download; then PRESSED=1; echo "   pressed DOWNLOAD (pass $i)"; break; fi
    echo "   DOWNLOAD was in the dump on pass $i but the sheet never settled, so nothing was pressed"
  fi
  # The sheet shows the link, the format and the source, and DOWNLOAD sits below the fold: a run
  # that only looked for the button called a working sheet broken (run 52021031188). The sheet is
  # nudged up on every pass where the app is on screen but the button is not.
  if grep -q "package=\"$PKG\"" "$OUT/04-panel-$i.xml" 2>/dev/null; then
    adb shell input swipe 540 1500 540 1050 300 >/dev/null 2>&1 || true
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
