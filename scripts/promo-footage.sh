#!/usr/bin/env bash
# Footage for the promo film, recorded on the emulator: the app doing the thing it is for, in takes
# a viewer can watch. Nothing here edits or crops - the promo agent does the framing. This script
# only records, and records in segments so a segment that dies costs one segment.
#
# The takes are continuous where the action is: paste, press and the card arriving are one take, and
# so are the quality tap, the download starting and the queue row filling. Every take has half a
# second of lead-in and half a second of settle, which is what lets an editor trim to a beat without
# landing mid-animation. Touches are shown on screen (show_touches), so the press is visible.
#
# The download is not sped up and not slowed down to look better: the file is served from the runner
# at a rate that lands it in about fifteen seconds, which is what a real download of that size looks
# like, and the queue row fills for as long as it really takes.
#
# 720x1280 is the size that survives here. 1080x1920 screenrecord killed the emulator.
set -u

APK="${1:?usage: promo-footage.sh <apk>}"
PKG=com.ak.grab
OUT=emulator-out-promo-footage
PORT=8766
URL="http://10.0.2.2:$PORT/page.html"
W=720
H=1280

mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
note() { echo "$*"; }
fail() { echo "PROMO FAIL: $*"; exit 1; }

# --- the screen the film is cut in ------------------------------------------------------------
adb shell wm size ${W}x${H} >/dev/null 2>&1 || true
adb shell wm density 320 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
# the touch point is drawn where the finger lands, so the press in the film is the real one
adb shell settings put system show_touches 1 >/dev/null 2>&1 || true
adb shell settings put system pointer_location 0 >/dev/null 2>&1 || true
note "== screen $(adb shell wm size | tr -d '\r' | tail -1), density $(adb shell wm density | tr -d '\r' | tail -1)"
adb shell screenrecord --help > "$OUT/screenrecord-help.txt" 2>&1 || true
note "== screenrecord options: $(tr '\n' ' ' < "$OUT/screenrecord-help.txt" | tr -s ' ')"

animations() {  # 0 = off, 1 = on
  adb shell settings put global window_animation_scale "$1" >/dev/null 2>&1 || true
  adb shell settings put global transition_animation_scale "$1" >/dev/null 2>&1 || true
  adb shell settings put global animator_duration_scale "$1" >/dev/null 2>&1 || true
}

dump() {
  command timeout 25 adb shell uiautomator dump --compressed /sdcard/ui.xml >/dev/null 2>&1
  command timeout 25 adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null
}

# bounds of the first node whose id, text or content-desc matches, as "x y"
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

tap_text() {
  local bounds
  bounds=$(find_node "$1" "$2")
  [ -n "$bounds" ] || return 1
  adb shell input tap $bounds
  return 0
}

# --- what the app downloads, served the way a link is served ----------------------------------
note "== two qualities of one clip, and a page that offers both"
ffmpeg -v error -y -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=20" \
  -f lavfi -i "sine=frequency=440:duration=20" \
  -c:v libx264 -preset veryfast -b:v 1500k -pix_fmt yuv420p -c:a aac -b:a 96k \
  -movflags +faststart /tmp/bb720.mp4 || fail "could not make the 720p clip"
ffmpeg -v error -y -f lavfi -i "testsrc2=size=640x360:rate=30:duration=20" \
  -f lavfi -i "sine=frequency=440:duration=20" \
  -c:v libx264 -preset veryfast -b:v 600k -pix_fmt yuv420p -c:a aac -b:a 96k \
  -movflags +faststart /tmp/bb360.mp4 || fail "could not make the 360p clip"
cat > /tmp/page.html <<'HTML'
<!doctype html><html><body>
<video controls width="360">
  <source src="bb720.mp4" type="video/mp4" label="720p">
  <source src="bb360.mp4" type="video/mp4" label="360p">
</video>
</body></html>
HTML
cat > /tmp/serve.py <<'PY'
import http.server, os, time
CHUNK = 32 * 1024
DELAY = 0.08          # ~400 KB/s: the 720p clip lands in about fifteen seconds, like a real one
class Slow(http.server.SimpleHTTPRequestHandler):
    def copyfile(self, source, output):
        while True:
            buf = source.read(CHUNK)
            if not buf:
                break
            try:
                output.write(buf)
            except Exception:
                return
            time.sleep(DELAY)
    def log_message(self, *args):
        pass
os.chdir("/tmp")
http.server.ThreadingHTTPServer(("0.0.0.0", 8766), Slow).serve_forever()
PY
python3 /tmp/serve.py >/dev/null 2>&1 &
SRV_PID=$!
sleep 2
# checked on the host's own loopback: 10.0.2.2 is the emulator's name for this machine and means
# nothing from the runner itself, which is how the first attempt failed while the server was up
UP=0
for i in $(seq 1 10); do
  if curl -sf "http://127.0.0.1:$PORT/page.html" -o /dev/null; then UP=1; break; fi
  sleep 1
done
[ "$UP" = "1" ] || fail "the page server is not answering on 127.0.0.1:$PORT"
note "   serving $URL"
note "   the clips: $(stat -c%s /tmp/bb720.mp4) bytes of 720p, $(stat -c%s /tmp/bb360.mp4) bytes of 360p"

# --- install, and get past the welcome flow with the camera off -------------------------------
note "== install"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
animations 0
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
FIELD=""
for i in $(seq 1 10); do
  sleep 3
  dump "welcome-$i"
  if [ -n "$(find_node "welcome-$i" home_link_input)" ]; then
    FIELD=$(find_node "welcome-$i" home_link_input)
    note "   the welcome flow is done (pass $i)"
    break
  fi
  tap_text "welcome-$i" "get started" || tap_text "welcome-$i" "continue" || tap_text "welcome-$i" "next" || true
done
[ -n "$FIELD" ] || fail "the app never reached its home screen"
note "   field at $FIELD"

# --- rehearsal: every coordinate and every wait, with the animations off ----------------------
note "== rehearsal: where the taps land and how long the card takes"
adb shell input tap $FIELD
sleep 1
adb shell input text "$URL" >/dev/null 2>&1 || true
sleep 1
dump "rehearsal-home"
HOME_DL=$(find_node "rehearsal-home" home_download_button)
[ -n "$HOME_DL" ] || HOME_DL=$(find_node "rehearsal-home" "download")
[ -n "$HOME_DL" ] || fail "the home screen has no DOWNLOAD button (dump: $OUT/rehearsal-home.xml)"
LIB=$(find_node "rehearsal-home" "library")
note "   DOWNLOAD at $HOME_DL, Library at ${LIB:-none}"

T0=$(date +%s)
adb shell input tap $HOME_DL
CARD=""
for i in $(seq 1 40); do
  sleep 2
  dump "rehearsal-card-$i"
  if [ -n "$(find_node "rehearsal-card-$i" "more options")" ]; then
    CARD="$OUT/rehearsal-card-$i.xml"
    break
  fi
done
[ -n "$CARD" ] || fail "the card never came up (dumps in $OUT)"
CARD_WAIT=$(( $(date +%s) - T0 ))
note "   the card arrived after ${CARD_WAIT}s"
note "   the card carries: $(python3 - "$CARD" <<'PY'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
print(" | ".join(t for t in (m.group(1) for m in re.finditer(r'text="([^"]*)"', data)) if t))
PY
)"

MORE=$(find_node "rehearsal-card-1" "more options")
[ -n "$MORE" ] || MORE=$(find_node "rehearsal-card-2" "more options")
QUALITY=$(python3 - "$OUT/rehearsal-card-1.xml" "$OUT/rehearsal-card-2.xml" "$OUT/rehearsal-card-3.xml" <<'PY'
import re, sys, os
best = ""
for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    data = open(path, encoding='utf-8', errors='ignore').read()
    for want in ("720", "1080", "480", "video with audio"):
        for node in re.finditer(r'<node[^>]*>', data):
            tag = node.group(0)
            t = re.search(r'text="([^"]*)"', tag)
            if not t or want not in t.group(1).lower():
                continue
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
            if b:
                x1, y1, x2, y2 = map(int, b.groups())
                print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}")
                raise SystemExit
PY
)
note "   More options at ${MORE:-none}, a quality row at ${QUALITY:-none}"

# More options, to find its back arrow and its start button
if [ -n "${MORE:-}" ]; then
  adb shell input tap $MORE
  sleep 3
  dump "rehearsal-more"
  MO_BACK=$(find_node "rehearsal-more" "mo_back")
  [ -n "$MO_BACK" ] || MO_BACK=$(find_node "rehearsal-more" "back")
  MO_START=$(find_node "rehearsal-more" "mo_start_download")
  note "   More options back at ${MO_BACK:-none}, start at ${MO_START:-none}"
  [ -n "${MO_BACK:-}" ] && adb shell input tap $MO_BACK
  sleep 2
fi

# the card's own download button, which is where a quality tap leads
dump "rehearsal-card-again"
CARD_DL=$(find_node "rehearsal-card-again" bottomsheet_download_button)
[ -n "$CARD_DL" ] || CARD_DL=$(find_node "rehearsal-card-again" "download")
note "   the card's download button at ${CARD_DL:-none}"

# put the app back on a clean home screen for the takes
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 1
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 3
animations 1
note "   animations on, touches on"

# --- recording --------------------------------------------------------------------------------
REC_PID=""
rec_start() {
  local name="$1" limit="$2"
  adb shell rm -f "/sdcard/$name.mp4" >/dev/null 2>&1 || true
  adb shell screenrecord --size ${W}x${H} --bit-rate 8000000 --time-limit "$limit" "/sdcard/$name.mp4" >/dev/null 2>&1 &
  REC_PID=$!
  sleep 1
}

rec_stop() {
  local name="$1"
  adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
  wait $REC_PID 2>/dev/null || true
  REC_PID=""
  sleep 2
  adb pull "/sdcard/$name.mp4" "$OUT/$name.mp4" > "$OUT/pull-$name.txt" 2>&1 || note "   could not pull $name"
  if [ -s "$OUT/$name.mp4" ]; then
    note "   $name: $(stat -c%s "$OUT/$name.mp4") bytes"
  else
    note "   $name: nothing landed"
  fi
}

echo "== take 1: the link goes in, the press, and the card arriving (one continuous take)"
rec_start take1-home-press-card 40
sleep 1                                    # lead-in
adb shell input tap $FIELD
sleep 1
adb shell input text "$URL" >/dev/null 2>&1 || true
sleep 1                                    # settle after the paste
adb shell input tap $HOME_DL
note "   pressed DOWNLOAD at $(date -u +%H:%M:%S)"
sleep $(( CARD_WAIT + 3 ))                 # the card arriving, plus its settle
rec_stop take1-home-press-card

if [ -n "${MORE:-}" ]; then
  echo "== take 2: More options"
  rec_start take2-more-options 20
  sleep 1
  adb shell input tap $MORE
  sleep 4
  [ -n "${MO_BACK:-}" ] && adb shell input tap $MO_BACK
  sleep 1
  rec_stop take2-more-options
  sleep 1
  # the back arrow closes More options and leaves the card underneath; if it took the card with it,
  # open the card again so take 3 starts on it
  dump "after-take2"
  if [ -z "$(find_node "after-take2" "more options")" ]; then
    note "   the card went with More options; opening it again"
    adb shell input tap $HOME_DL
    sleep $(( CARD_WAIT + 2 ))
  fi
fi

echo "== take 3: a quality row tapped, the download starting, the queue row filling (one take)"
rec_start take3-quality-download-queue 75
sleep 1
if [ -n "${QUALITY:-}" ]; then
  adb shell input tap $QUALITY
  note "   tapped the quality row at $QUALITY"
else
  note "   no quality row was found; the take shows the card as it opens"
fi
sleep 2
[ -n "${CARD_DL:-}" ] && adb shell input tap $CARD_DL
note "   started the download at $(date -u +%H:%M:%S)"
sleep 25
rec_stop take3-quality-download-queue

echo "== waiting for the file to land, with the camera off"
LANDED=""
for i in $(seq 1 60); do
  sleep 3
  if adb shell "ls '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab' 2>/dev/null" | grep -qiE '\.(mp4|m4a|mkv|webm)$'; then
    LANDED=$(adb shell "ls -1 '/sdcard/Movies/AK Grab' '/sdcard/Music/AK Grab' 2>/dev/null" | tr -d '\r' | grep -iE '\.(mp4|m4a|mkv|webm)$' | head -1)
    note "   landed: $LANDED after about $(( i * 3 ))s"
    break
  fi
done
[ -n "$LANDED" ] || note "   nothing landed within three minutes; the library take may be empty"

echo "== take 4: the library with the item in it"
if [ -n "${LIB:-}" ]; then
  rec_start take4-library 15
  sleep 1
  adb shell input tap $LIB
  sleep 4
  rec_stop take4-library
else
  note "   no Library tab was found; skipping"
fi

echo "== take 5: the share sheet over another app"
OTHER=""
for app in "com.google.android.youtube/com.google.android.youtube.HomeActivity" \
           "com.android.chrome/com.google.android.apps.chrome.Main" \
           "com.android.settings/.Settings"; do
  if adb shell am start -n "$app" >/dev/null 2>&1; then
    sleep 4
    if adb shell dumpsys activity activities 2>/dev/null | grep -qi "$(echo "$app" | cut -d/ -f1)"; then
      OTHER="$app"
      break
    fi
  fi
done
note "   the app behind the share sheet: ${OTHER:-none}"
rec_start take5-share-sheet 20
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://www.youtube.com/watch?v=aqz-KE-bpKQ" >/dev/null 2>&1 || true
sleep 6
rec_stop take5-share-sheet

# --- what was recorded ------------------------------------------------------------------------
echo "== the clips"
: > "$OUT/manifest.txt"
for f in "$OUT"/take*.mp4; do
  [ -s "$f" ] || continue
  ffprobe -v error -show_entries stream=codec_name,width,height,avg_frame_rate,r_frame_rate \
    -show_entries format=duration,size -of default=noprint_wrappers=1 "$f" >> "$OUT/manifest.txt" 2>&1
  echo "--- $f" >> "$OUT/manifest.txt"
  note "   $(basename "$f"): $(ffprobe -v error -show_entries format=duration,size -of csv=p=0 "$f" 2>/dev/null), $(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate -of csv=p=0 "$f" 2>/dev/null)"
done
cat "$OUT/manifest.txt" 2>/dev/null || true

kill $SRV_PID 2>/dev/null || true
echo "== done: $(ls -1 "$OUT"/take*.mp4 2>/dev/null | wc -l) clips in $OUT"
