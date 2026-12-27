#!/bin/bash
# The two notification facts that only Android 16 can show, on an API 36 emulator:
#   1. the card the shade draws, measured in the frame;
#   2. the percentage in the status bar, which is a promoted ongoing notification.
#
# It does not repeat the API 34 smoke run. It installs the APK, walks the onboarding, starts one
# multi-format download and photographs the shade while it runs. The card's width is recorded as a
# number either way; only the promoted chip is pass or fail, because that is the thing this device
# exists to prove.
set -u
PKG=com.ak.grab

# Pinned, not inherited: 1080x1920 at 420 dpi is the size every capture job in this repo uses, and a
# frame that only looks the same because the runner image happened to boot that way is a frame that
# changes shape when the image does.
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
adb shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
APK="${1:?usage: notification-api36.sh <apk>}"
OUT=emulator-out-api36
mkdir -p "$OUT"
FAILURES=0
fail() { echo "API36 FAIL: $*"; FAILURES=$((FAILURES + 1)); }
note() { echo "NOTE: $*"; echo "$*" >> "$OUT/notes.txt"; }
adb() { command timeout 60 adb "$@"; }

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
  if head -c 8 "$OUT/$1.png" 2>/dev/null | od -An -tx1 | tr -d ' \n' | grep -qi '^89504e470d0a1a0a'; then
    echo "   shot $1"
  else
    fail "screencap $1 produced no png"
  fi
}

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null; }

tap_text() {
  local pattern="$1" bounds
  dump ui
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
  [ -z "$bounds" ] && return 1
  adb shell input tap $bounds
  return 0
}

echo "== the API level this job exists for"
adb shell getprop ro.build.version.sdk | tr -d '\r' > "$OUT/sdk.txt"
cat "$OUT/sdk.txt"
SDK=$(tr -d '\r\n' < "$OUT/sdk.txt")
[ "$SDK" -ge 36 ] || fail "this job is on API $SDK, not 36, so nothing here is proven"

echo "== where this script is writing"
pwd
ls -la "$OUT" | head -3

echo "== installing"
adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed (see install.txt)"

# The app has to be allowed to post at all. The API 34 smoke run grants nothing on purpose, to
# prove the app works with every permission denied - but this job exists to photograph the card, and
# on API 36 a denied POST_NOTIFICATIONS puts the app's channel at importance NONE: the API 36 run
# photographed a shade with no AK Grab row in it while dumpsys still listed the notification.
echo "== allowing notifications, because this job exists to photograph one"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell dumpsys notification --noredact 2>/dev/null | grep -i "importance=" | head -3 > "$OUT/importance-before.txt" || true
cat "$OUT/importance-before.txt"

echo "== launching and clearing onboarding"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || fail "could not launch"
sleep 15
for i in $(seq 1 10); do
  if tap_text "Get started" || tap_text "Next" || tap_text "Allow" || tap_text "Continue" || tap_text "Done" || tap_text "Finish"; then
    sleep 4
  else
    break
  fi
done

echo "== one download, and the shade while it runs"
# The card is going on the public README, so its title has to read like a video a person downloads.
# The previous take's card said "bipbop_16x9_variant", which is a test rig's name. The page is served
# from the runner with a real title, and the file is handed over in small pieces so the card is caught
# mid-download with a percentage on it instead of at zero or at a hundred.
#
# The title is "Sintel" rather than "Big Buck Bunny" on purpose: every earlier take came out as
# "Big Buck Bunny (1)" even with the folder cleared, so the device had already named that file once.
# A title nothing on this device has downloaded is the only way to photograph a clean card.
# An earlier download of the same file is still on the device from the previous pass, and Android
# numbers the second one: the card read "Big Buck Bunny (1)". The folder is emptied first.
adb shell "rm -rf '/sdcard/Movies/AK Grab'" >/dev/null 2>&1 || true
PAGEDIR="$OUT/notifpage"
mkdir -p "$PAGEDIR"
curl -sSL --max-time 240 -o "$PAGEDIR/bbb.mp4" \
  "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_30MB.mp4" \
  || note "the sample video did not download, so the card's title will be the link again"
ls -l "$PAGEDIR/bbb.mp4" > "$OUT/notifpage-file.txt" 2>&1 || true
cat > "$PAGEDIR/page.html" <<'NP1'
<!doctype html><html><head><title>Sintel</title></head>
<body><video src="/bbb.mp4" controls width="480"></video></body></html>
NP1
cat > "$PAGEDIR/serve.py" <<'NP2'
import http.server, os, time
CHUNK = 16 * 1024
RATE = 0.06          # 16 KB every 60 ms is about 260 KB/s, so a 30 MB file takes about two minutes
class Slow(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        path = self.translate_path(self.path)
        if self.path.startswith("/bbb.mp4") and os.path.isfile(path):
            size = os.path.getsize(path)
            self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            try:
                with open(path, "rb") as f:
                    while True:
                        b = f.read(CHUNK)
                        if not b:
                            break
                        self.wfile.write(b)
                        self.wfile.flush()
                        time.sleep(RATE)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        return super().do_GET()
    def log_message(self, *args):
        pass
os.chdir(os.path.dirname(os.path.abspath(__file__)))
http.server.ThreadingHTTPServer(("0.0.0.0", 8765), Slow).serve_forever()
NP2
python3 "$PAGEDIR/serve.py" >/dev/null 2>&1 &
SRV_PID=$!
sleep 2
URL="http://10.0.2.2:8765/page.html"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" \
  --ez ak.promote true \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
# The API 36 emulator is slower to draw the panel than API 34: on cb07ec1 the ten-round loop ran out
# before DOWNLOAD was on screen, and the run failed on a harness timeout rather than on a card. The
# poll is longer, and the panel is scrolled on every round so the button comes into view either way.
# The first two API 36 runs on this script failed with the launcher on screen and no sign of the app
# at all, and the job log could not say why: everything the script does is redirected into files. So
# the app's own pid and the last of logcat are captured here, and a missing process or a crash is read
# from the artifact instead of guessed at.
adb shell pidof "$PKG" > "$OUT/pid-after-share.txt" 2>&1 || true
# which activity is actually on top: the process being alive and the activity being foregrounded are
# two different facts, and the dumps kept showing the launcher while the pid existed
adb shell dumpsys activity activities 2>/dev/null | grep -E "mResumedActivity|topResumedActivity" > "$OUT/resumed-after-share.txt" 2>&1 || true
shot_panel_early() { adb exec-out screencap -p > "$OUT/after-share.png" 2>/dev/null || true; }
shot_panel_early
adb logcat -d -t 600 > "$OUT/logcat-after-share.txt" 2>&1 || true
for i in $(seq 1 20); do
  sleep 4
  dump ui-panel
  grep -qiE "buck|bunny" "$OUT/ui-panel.xml" 2>/dev/null && grep -q 'text="DOWNLOAD"' "$OUT/ui-panel.xml" 2>/dev/null && break
  adb shell input swipe 540 1190 540 920 300 >/dev/null 2>&1 || true
done
grep -q 'text="DOWNLOAD"' "$OUT/ui-panel.xml" 2>/dev/null || note "DOWNLOAD still not on the panel after 80s (ui-panel.xml)"
# captured after the poll, not only before it: the first capture landed 0.1 s after the process
# started, so it showed the app being born and nothing about what happened to it afterwards
adb shell pidof "$PKG" > "$OUT/pid-after-poll.txt" 2>&1 || true
adb logcat -d -t 800 > "$OUT/logcat-after-poll.txt" 2>&1 || true
tap_text "DOWNLOAD" || fail "could not press DOWNLOAD, so no card was made"
# Wait for the app's own notification rather than for a fixed number of seconds: the first API 36
# run photographed the shade 25s after the press and found no card at all, which says nothing about
# promotion and everything about the wait.
FOUND=0
for i in $(seq 1 18); do
  sleep 5
  adb shell dumpsys notification --noredact 2>/dev/null | grep -q "$PKG" && { FOUND=1; echo "   the app's notification exists after $((i * 5))s"; break; }
done
[ "$FOUND" = "1" ] || fail "no notification from $PKG appeared within 90s of the press"
sleep 3

echo "== the card, in the frame"
# Wait for a real percentage before the shutter. The first two runs photographed the preparing state,
# where the title is still the URL and the tracker has no number in it, and called it the card.
# The API 36 emulator spends about two minutes fetching formats before the first percentage, and the
# download itself is another ninety seconds: 120s of waiting photographed the preparing card twice.
for i in $(seq 1 60); do
  if adb shell dumpsys notification --noredact 2>/dev/null | grep -qE "shortCriticalText|text=\"?[0-9]{1,3}%|progress=[1-9]"; then
    echo "   a percentage is in the notification after $((i * 5))s"
    break
  fi
  sleep 5
done
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 4
ls -la "$OUT" | head -5
shot card-api36
adb shell dumpsys notification --noredact > "$OUT/dumpsys-notification.txt" 2>&1 || true

echo "== the status bar percentage"
if grep -qiE "shortCriticalText|promot" "$OUT/dumpsys-notification.txt"; then
  echo "   the dump names a promoted notification or its short critical text:"
  grep -iE "shortCriticalText|promot" "$OUT/dumpsys-notification.txt" | head -5
else
  fail "the dump names neither a promoted notification nor a short critical text (emulator-out-api36/dumpsys-notification.txt)"
fi
if grep -qE "text=\"?[0-9]{1,3}%\"?" "$OUT/dumpsys-notification.txt"; then
  echo "   a percentage is in the notification's own text"
else
  note "no percentage string in the dump: the card was still preparing when the shade was photographed"
fi

python3 scripts/assert_card_frame.py "$OUT/card-api36.png" 2.625 380.0 74.0 40 \
  && echo "   the card is the render's 380dp" \
  || note "the card is not the render's 380dp; the number above is the measurement for this device"

echo "== the same card in the dark, for the film"
# The film is dark end to end, and in light mode this card is a white slab in the middle of it. This is
# the same notification with the system in dark mode: the system's own dark card, captured, not a card
# composited onto a dark plate. Taken here, after the light card has been measured, so the measurement
# above stays comparable with every earlier run.
adb shell cmd uimode night yes >/dev/null 2>&1 || true
sleep 5
adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 5
shot card-api36-dark
adb shell dumpsys notification --noredact > "$OUT/dumpsys-notification-dark.txt" 2>&1 || true
if grep -q "com.ak.grab" "$OUT/dumpsys-notification-dark.txt" 2>/dev/null; then
  echo "   the app's notification is in the shade in the dark frame"
else
  note "the dark frame may not carry the app's notification: see dumpsys-notification-dark.txt"
fi
adb shell cmd statusbar collapse >/dev/null 2>&1 || true
sleep 1
adb shell cmd uimode night no >/dev/null 2>&1 || true
sleep 3

echo "== the same card with promotion off: does the platform draw the card when it is not a chip"
# A promoted ongoing notification is drawn by the platform's own Live Update layout. The frame above
# shows that layout (the app name and the URL), not the card, so the card and the chip are a choice.
# This pass asks for no promotion and photographs the same moment.
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" \
  --ez ak.promote false \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
for i in $(seq 1 20); do
  sleep 4
  dump ui-panel-nopromo
  grep -qiE "buck|bunny" "$OUT/ui-panel-nopromo.xml" 2>/dev/null && grep -q 'text="DOWNLOAD"' "$OUT/ui-panel-nopromo.xml" 2>/dev/null && break
  adb shell input swipe 540 1190 540 920 300 >/dev/null 2>&1 || true
done
if tap_text "DOWNLOAD"; then
  NOPROMO=0
  for i in $(seq 1 18); do
    sleep 5
    adb shell dumpsys notification --noredact 2>/dev/null | grep -q "$PKG" && { NOPROMO=1; break; }
  done
  if [ "$NOPROMO" = "1" ]; then
    for i in $(seq 1 60); do
      if adb shell dumpsys notification --noredact 2>/dev/null | grep -qE "shortCriticalText|text=\"?[0-9]{1,3}%|progress=[1-9]"; then break; fi
      sleep 5
    done
    adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
    sleep 4
    shot card-api36-nopromo
    adb shell dumpsys notification --noredact > "$OUT/dumpsys-notification-nopromo.txt" 2>&1 || true
    dump ui-card-nopromo
    if grep -qE 'text="[^"]*(AK GRAB|Saving to|Big_Buck|bipbop)' "$OUT/ui-card-nopromo.xml" 2>/dev/null; then
      echo "   with promotion off the shade draws the app's own card"
    else
      note "with promotion off the shade still does not show the app's card (ui-card-nopromo.xml)"
    fi
  else
    note "with promotion off no notification appeared, so the second frame is missing"
  fi
else
  note "the panel did not offer DOWNLOAD for the second pass"
fi

if [ "$FAILURES" -ne 0 ]; then
  echo "API36: $FAILURES assertion(s) failed"
  exit 1
fi
echo "API36: all assertions passed"
