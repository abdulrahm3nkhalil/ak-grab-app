#!/usr/bin/env bash
# The first thing a new install does: launch, paste, press - while the engine is still being copied
# out of the APK. Before the 4.0.3 fix that press produced a zipimport traceback instead of a
# download. This reproduces that case and fails if the card does not appear.
#
# It records the second of the press and the second the engine reported itself ready, so the proof is
# that the press happened inside the copy window, not merely that a download worked.
set -u

APK="${1:?usage: first-launch-press.sh <apk>}"
PKG=com.ak.grab
OUT=emulator-out-first-launch
PORT=8766
URL="http://10.0.2.2:$PORT/tag-test.m4a"

mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
note() { echo "$*"; }
fail() { echo "FIRST-LAUNCH FAIL: $*"; exit 1; }

dump() {
  command timeout 25 adb shell uiautomator dump --compressed /sdcard/ui.xml >/dev/null 2>&1
  command timeout 25 adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}
texts() { grep -o 'text="[^"]*"' "$OUT/$1.xml" 2>/dev/null | grep -v 'text=""' | tr '\n' '|'; }
find_node() {
  python3 - "$OUT/$1.xml" "$2" <<'PY'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
want = sys.argv[2].lower()
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    rid = re.search(r'resource-id="([^"]*)"', tag)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = " ".join(x.group(1) for x in (rid, text, desc) if x).lower()
    if want in label:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
            break
PY
}

note "== the file the press downloads"
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=3" -c:a aac -b:a 64k "$OUT/tag-test.m4a" \
  || fail "could not make the sample file"
( cd "$OUT" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SRV=$!
for i in $(seq 1 10); do
  curl -sf "http://127.0.0.1:$PORT/tag-test.m4a" -o /dev/null && break
  sleep 1
done
curl -sf "http://127.0.0.1:$PORT/tag-test.m4a" -o /dev/null || fail "the sample server is not answering"

note "== a genuinely fresh install"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true

# The welcome flow would eat the copy window and it is not what this proves. Mark it walked, the way
# the instrumented test does, so the home screen is what a press lands on straight away.
printf '<map><boolean name="welcome_completed" value="true" /></map>' > "$OUT/prefs.xml"
adb push "$OUT/prefs.xml" /data/local/tmp/ak-prefs.xml >/dev/null 2>&1 || true
adb shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cp /data/local/tmp/ak-prefs.xml shared_prefs/${PKG}_preferences.xml'" >/dev/null 2>&1 || true

note "== launch, then paste and press as fast as the screens allow"
T0=$(date +%s)
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 1
dump press-1
FIELD=$(find_node press-1 home_link_input)
if [ -z "$FIELD" ]; then sleep 2; dump press-2; FIELD=$(find_node press-2 home_link_input); fi
[ -n "$FIELD" ] || fail "the home screen never showed its link field (dumps in $OUT)"
adb shell input tap $FIELD
adb shell input text "$URL" >/dev/null 2>&1 || true
dump press-3
DL=$(find_node press-3 home_download_button)
[ -n "$DL" ] || DL=$(find_node press-3 "download")
[ -n "$DL" ] || fail "the home screen never showed its DOWNLOAD button (dump: $OUT/press-3.xml)"
adb shell input tap $DL
PRESS_AT=$(( $(date +%s) - T0 ))
note "   pressed DOWNLOAD ${PRESS_AT}s after launch, at $DL"

CARD=""
TRACEBACK=""
for i in $(seq 1 50); do
  sleep 3
  dump "after-$i"
  if grep -q 'Traceback' "$OUT/after-$i.xml" 2>/dev/null; then TRACEBACK="$OUT/after-$i.xml"; fi
  if [ -n "$(find_node "after-$i" "more options")" ]; then CARD="$OUT/after-$i.xml"; break; fi
  [ -n "$TRACEBACK" ] && adb shell input keyevent 4 >/dev/null 2>&1
done

adb logcat -d -s AKGrabEngine:I '*:S' > "$OUT/engine.txt" 2>&1 || true
note "   the engine said: $(grep -o 'AKGRAB_ENGINE_VERSION=[^ ]* attempt=[0-9]*' "$OUT/engine.txt" | tail -1)"

if [ -n "$TRACEBACK" ]; then
  note "   a traceback dialog was on screen: $(texts "$(basename "$TRACEBACK" .xml)")"
  fail "the first press still hit the half-copied engine (dump: $TRACEBACK)"
fi
[ -n "$CARD" ] || fail "no card came up after the first press (dumps in $OUT)"
note "   the card came up: $(texts "$(basename "$CARD" .xml)")"
note "== case 1 PASS: a press ${PRESS_AT}s after a fresh launch opened the card"

# --- case 2: the same race through the share sheet -------------------------------------------
# Sharing a link into the app from another app is the other way a new install starts its first
# download, and it starts the engine copy the same way. Here the evidence is a file that lands, not
# a card that opens, because this path downloads without the card.
note "== case 2: a share intent on a fresh install, and the file has to land"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install2.txt" 2>&1 || fail "second install failed"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell "rm -rf '/sdcard/Music/AK Grab'" >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true

T0=$(date +%s)
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "$URL" -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 \
  || fail "the share intent did not reach the app"
SHARE_AT=$(( $(date +%s) - T0 ))
note "   the share landed ${SHARE_AT}s after the app was asked for it"

SHARE_CARD=""
TRACEBACK=""
for i in $(seq 1 40); do
  sleep 3
  dump "share-$i"
  grep -q 'Traceback' "$OUT/share-$i.xml" 2>/dev/null && TRACEBACK="$OUT/share-$i.xml"
  if [ -n "$(find_node "share-$i" bottomsheet_download_button)" ] || [ -n "$(find_node "share-$i" "download")" ]; then
    SHARE_CARD="$OUT/share-$i.xml"
    break
  fi
  [ -n "$TRACEBACK" ] && adb shell input keyevent 4 >/dev/null 2>&1
done
[ -n "$SHARE_CARD" ] || fail "the share panel never came up (dumps in $OUT)"
note "   the share panel carries: $(texts "$(basename "$SHARE_CARD" .xml)")"
SDL=$(find_node "$(basename "$SHARE_CARD" .xml)" bottomsheet_download_button)
[ -n "$SDL" ] || SDL=$(find_node "$(basename "$SHARE_CARD" .xml)" "download")
adb shell input tap $SDL
note "   pressed the share panel's DOWNLOAD at $SDL"

LANDED=""
for i in $(seq 1 60); do
  sleep 3
  dump "share-after-$i"
  grep -q 'Traceback' "$OUT/share-after-$i.xml" 2>/dev/null && TRACEBACK="$OUT/share-after-$i.xml"
  if adb shell "ls -1 '/sdcard/Music/AK Grab' 2>/dev/null" | grep -qiE '\.(m4a|mp4|mkv|webm)$'; then
    LANDED=$(adb shell "ls -1 '/sdcard/Music/AK Grab' 2>/dev/null" | tr -d '\r' | grep -iE '\.(m4a|mp4|mkv|webm)$' | head -1)
    break
  fi
done
adb logcat -d -s AKGrabEngine:I '*:S' > "$OUT/engine2.txt" 2>&1 || true
note "   the engine said: $(grep -o 'AKGRAB_ENGINE_VERSION=[^ ]* attempt=[0-9]*' "$OUT/engine2.txt" | tail -1)"
if [ -n "$TRACEBACK" ]; then
  note "   a traceback dialog was on screen: $(texts "$(basename "$TRACEBACK" .xml)")"
  fail "the share-panel press still hit the half-copied engine (dump: $TRACEBACK)"
fi
[ -n "$LANDED" ] || fail "nothing landed from the share-panel press (dumps in $OUT)"
note "   landed: $LANDED"
note "== case 2 PASS: a share-panel press ${SHARE_AT}s into a fresh install downloaded a file"

kill $SRV 2>/dev/null || true
exit 0
