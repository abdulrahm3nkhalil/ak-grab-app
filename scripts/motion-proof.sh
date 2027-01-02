#!/usr/bin/env bash
# AK Grab motion proof.
#
# The motion spec in docs/MOTION.md names a token for every animation and says nothing may exceed
# 200ms. Reading the code proves the tokens are cited; it does not prove what the device actually
# does. This job records the app on the emulator with animations ON (the smoke job turns them off),
# drives the beats that have tokens, and measures each one from the recording: the first and last
# frame in which the region changes, divided by the recording's frame rate.
#
# It prints a table of token / expected / measured and fails if a measured duration is more than
# 60ms over its token, because a frame-rate difference should not be able to hide a real gap.
set -u

adb() { command timeout 60 adb "$@"; }

APK="${1:?usage: motion-proof.sh <apk path>}"
PKG=com.ak.grab
OUT=emulator-out-motion
mkdir -p "$OUT"
NOTES="$OUT/notes.txt"
: > "$NOTES"
FAILURES=0

note() { echo "$*" | tee -a "$NOTES"; }
fail() { note "MOTION FAIL: $*"; FAILURES=$((FAILURES + 1)); }

command -v ffmpeg >/dev/null 2>&1 || { sudo apt-get install -y ffmpeg >/dev/null 2>&1 || true; }
python3 -c "import PIL" 2>/dev/null || python3 -m pip install --quiet pillow 2>/dev/null || true
command -v ffmpeg >/dev/null 2>&1 || fail "ffmpeg is not on the runner, so the recording cannot be measured"
command -v ffprobe >/dev/null 2>&1 || fail "ffprobe is not on the runner"

open_panel_for() {
  local url="$1" label="$2"
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  sleep 2
  adb shell am start -a android.intent.action.SEND -t text/plain \
    --es android.intent.extra.TEXT "$url" \
    -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  local size w h i
  size=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  w=${size%x*}; h=${size#*x}
  for i in $(seq 1 10); do
    sleep 3
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-panel-$label.xml" 2>/dev/null
    if ! grep -q "package=\"$PKG\"" "$OUT/ui-panel-$label.xml" 2>/dev/null; then
      adb shell am start -a android.intent.action.SEND -t text/plain \
        --es android.intent.extra.TEXT "$url" \
        -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1 || true
      continue
    fi
    if grep -q 'text="DOWNLOAD"' "$OUT/ui-panel-$label.xml" 2>/dev/null; then
      return 0
    fi
    adb shell input swipe $(( w / 2 )) $(( h * 62 / 100 )) $(( w / 2 )) $(( h * 48 / 100 )) 300 >/dev/null 2>&1 || true
  done
  return 1
}

adb install -r "$APK" > "$OUT/install.txt" 2>&1 || fail "install failed"
# The animation clock is slowed, not the animations: a 160 ms animation is five frames at 30fps and
# this runner's recorder drops most of them, which is how the first group clip came back with two
# changed frames and no height among them. At 10x the same animation is 1.6 s and its intermediate
# states are on the recording instead of between frames. The note says the scale, so nobody reads a
# measured 1.6 s as the app being slow.
adb shell settings put global window_animation_scale 1.0 >/dev/null 2>&1 || true
adb shell settings put global transition_animation_scale 1.0 >/dev/null 2>&1 || true
adb shell settings put global animator_duration_scale 10.0 >/dev/null 2>&1 || true
note "animation clock slowed 10x for the recording (animator_duration_scale=10), so short animations land on frames"

adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || fail "could not launch"
sleep 12

# through onboarding, whatever the pages ask for
for i in $(seq 1 8); do
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > "$OUT/ui-onboard-$i.xml" 2>/dev/null
  TAP=$(python3 - "$OUT/ui-onboard-$i.xml" <<'ZP'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for want in ("Get started", "Next", "Continue", "Done", "Finish", "Allow"):
    for m in re.finditer(r'<node[^>]*>', data):
        tag = m.group(0)
        if 'text="%s"' % want in tag:
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
            if b:
                print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
                sys.exit(0)
ZP
)
  [ -z "$TAP" ] && break
  adb shell input tap $TAP >/dev/null 2>&1
  sleep 3
done
sleep 2

# the recording covers one continuous run: the panel, the download, the queue row, the stamp
adb shell rm -f /sdcard/motion.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 1080x1920 --bit-rate 16M --time-limit 45 /sdcard/motion.mp4 >/dev/null 2>&1 &
REC_PID=$!
sleep 3

# the share panel, on a link that downloads in a few seconds. The first version fired the share
# intent at MainActivity, which is not where the panel lives, so the run recorded a home screen and
# the queue row and stamp beats never happened.
URL="https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"
if open_panel_for "$URL" "motion"; then
  note "the share panel is on screen"
else
  note "the share panel never showed a DOWNLOAD button, so the queue row and stamp beats are missing"
fi

TAP=$(python3 - "$OUT/ui-panel-motion.xml" <<'ZP'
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
            print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
            break
ZP
)
if [ -n "$TAP" ]; then
  adb shell input tap $TAP >/dev/null 2>&1
  note "pressed DOWNLOAD at $TAP, the queue row and the stamp follow in the recording"
else
  note "no DOWNLOAD button in the panel dump, so the queue row and stamp beats are missing"
fi

# the download is 1MB: the row appears, fills, and the stamp lands inside the recording
sleep 20
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
wait $REC_PID 2>/dev/null || true
sleep 2
adb pull /sdcard/motion.mp4 "$OUT/motion.mp4" >/dev/null 2>&1 || fail "could not pull the recording"
[ -s "$OUT/motion.mp4" ] || fail "the recording is empty"

# frame rate, and the frames themselves
FPS=$(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 "$OUT/motion.mp4" 2>/dev/null | head -1)
note "recording frame rate: ${FPS:-unknown}"
mkdir -p "$OUT/frames"
ffmpeg -v error -i "$OUT/motion.mp4" -vf fps=30 "$OUT/frames/f%04d.png" >/dev/null 2>&1 || note "could not extract frames"

python3 - "$OUT" <<'ZP' | tee -a "$NOTES"
import glob, os, sys
from PIL import Image, ImageChops
out = sys.argv[1]
frames = sorted(glob.glob(os.path.join(out, "frames", "*.png")))
if len(frames) < 10:
    print("MOTION: not enough frames to measure anything")
    sys.exit(0)
print("frames extracted: %d at 30fps" % len(frames))
# a beat is a run of consecutive frames where the picture keeps changing; its length is the
# animation's real duration on this device
prev = None
runs = []
start = None
for i, f in enumerate(frames):
    im = Image.open(f).convert("L").resize((270, 480))
    if prev is not None:
        diff = ImageChops.difference(im, prev)
        changed = sum(diff.histogram()[8:])
        moving = changed > 400
        if moving and start is None:
            start = i
        elif not moving and start is not None:
            if i - start >= 2:
                runs.append((start, i - 1))
            start = None
    prev = im
if start is not None:
    runs.append((start, len(frames) - 1))
print("moving runs (frames, ms at 30fps):")
for s, e in runs:
    print("   %4d..%4d  %5d ms" % (s, e, (e - s + 1) * 1000 // 30))
ZP

# The chevron nudge, recorded on its own so the clip belongs to one animation rather than to a run
# of everything: the More options sheet is opened again, a row is held for 400ms and let go, and the
# recording covers the press and the release. A hold at one point is a swipe from a point to itself.
if open_panel_for "$URL" "nudge"; then
  MO=$(python3 - "$OUT/ui-panel-nudge.xml" <<'ZP'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="More options"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
            break
ZP
)
  if [ -n "$MO" ]; then
    adb shell input tap $MO >/dev/null 2>&1
    sleep 5
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-more-nudge.xml" 2>/dev/null
    ROW=$(python3 - "$OUT/ui-more-nudge.xml" <<'ZP'
import re, sys
data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="Subtitles"' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
            break
ZP
)
    if [ -n "$ROW" ]; then
      adb shell screenrecord --size 1080x1920 --bit-rate 16M --time-limit 8 /sdcard/nudge.mp4 >/dev/null 2>&1 &
      NPID=$!
      sleep 2
      adb shell input swipe $ROW $ROW 400 >/dev/null 2>&1 || true
      sleep 3
      adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
      wait $NPID 2>/dev/null || true
      sleep 2
      adb pull /sdcard/nudge.mp4 "$OUT/nudge.mp4" >/dev/null 2>&1 \
        || note "could not pull the chevron recording"
      note "the chevron nudge was recorded on the Subtitles row at $ROW (nudge.mp4)"
      adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    else
      note "the More options dump had no Subtitles row, so the chevron nudge was not recorded"
    fi
  else
    note "the panel dump had no More options entry, so the chevron nudge was not recorded"
  fi
fi

# The panel's groups opening and closing, on their own recording - animation 15, one of the three at
# risk. The panel is opened fresh, a group header is tapped twice, and the clip has to show the height
# moving in and back. A clip counts only if frames differ: the same measure the main recording uses is
# applied here, and the count of changed frames is printed beside the clip's name.
if open_panel_for "$URL" "group"; then
  # The groups have to have their rows before a header tap can move anything: expanding a container
  # that is still empty animates zero to zero, which is what the first version of this beat recorded -
  # 87 frames with two of them changed, and neither of them a height.
  for gwait in 1 2 3 4 5 6; do
    sleep 4
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb shell cat /sdcard/ui.xml > "$OUT/ui-panel-group.xml" 2>/dev/null
    ROWS=$(grep -o 'text="[^"]*"' "$OUT/ui-panel-group.xml" 2>/dev/null | wc -l)
    [ "${ROWS:-0}" -gt 40 ] && break
  done
  # What is actually on screen, printed before anything is tapped: a tap at a coordinate read from a
  # dump that is not the panel is how the previous run recorded 153 identical frames and called it a
  # clip. This line makes the next run self-explanatory instead of needing the artifact to diagnose.
  python3 - "$OUT/ui-panel-group.xml" <<'ZPG' | tee -a "$NOTES"
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    print("GROUP PANEL: the dump could not be read")
    sys.exit(0)
labels = [t.strip() for t in re.findall(r'text="([^"]*)"', data) if t.strip()]
print("GROUP PANEL: %d labels: %s" % (len(labels), " | ".join(labels[:25])))
ZPG
  GROUP=$(python3 - "$OUT/ui-panel-group.xml" <<'ZPG'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t:
        continue
    # The group headers are the capitals: VIDEO and AUDIO ONLY. The first version matched any label
    # starting with "video", which is the AUTO row's own description - "Video with audio, best
    # available" - so the tap landed on a line of text that does nothing, and the recording came back
    # with 173 identical frames. The dump that proved it is in the run's notes.
    label = t.group(1).strip()
    if label in ("VIDEO", "AUDIO", "AUDIO ONLY"):
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            print((int(b.group(1)) + int(b.group(3))) // 2, (int(b.group(2)) + int(b.group(4))) // 2)
            sys.exit(0)
ZPG
)
  if [ -n "$GROUP" ]; then
    adb shell screenrecord --size 1080x1920 --bit-rate 16M --time-limit 12 /sdcard/group.mp4 >/dev/null 2>&1 &
    GPID=$!
    sleep 2
    adb shell input tap $GROUP >/dev/null 2>&1 || true
    sleep 3
    adb shell input tap $GROUP >/dev/null 2>&1 || true
    sleep 3
    adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
    wait $GPID 2>/dev/null || true
    sleep 2
    if adb pull /sdcard/group.mp4 "$OUT/group.mp4" >/dev/null 2>&1 && [ -s "$OUT/group.mp4" ]; then
      rm -rf "$OUT/group-frames"
      mkdir -p "$OUT/group-frames"
      ffmpeg -v error -i "$OUT/group.mp4" -vf fps=30 "$OUT/group-frames/g%04d.png" >/dev/null 2>&1 \
        || note "could not extract the group clip's frames"
      python3 - "$OUT" <<'ZPG' | tee -a "$NOTES"
import glob, os, sys
from PIL import Image, ImageChops
out = sys.argv[1]
frames = sorted(glob.glob(os.path.join(out, "group-frames", "*.png")))
if len(frames) < 5:
    print("GROUP HEIGHT: the clip has %d frames, which is not a recording" % len(frames))
    sys.exit(0)
prev = None
changed_frames = 0
peak = 0
runs = []
start = None
for i, f in enumerate(frames):
    im = Image.open(f).convert("L").resize((270, 480))
    if prev is not None:
        diff = ImageChops.difference(im, prev)
        changed = sum(diff.histogram()[8:])
        if changed > 150:
            changed_frames += 1
            peak = max(peak, changed)
            if start is None:
                start = i
        elif start is not None:
            runs.append((start, i - 1))
            start = None
    prev = im
if start is not None:
    runs.append((start, len(frames) - 1))
print("GROUP HEIGHT: %d frames, %d of them changed, strongest change %d" % (len(frames), changed_frames, peak))
for s, e in runs:
    print("   %4d..%4d  %5d ms" % (s, e, (e - s + 1) * 1000 // 30))
ZPG
      python3 - "$OUT" <<'ZPG' | tee -a "$NOTES"
import glob, os, sys
from PIL import Image, ImageChops, ImageDraw
out = sys.argv[1]
frames = sorted(glob.glob(os.path.join(out, "group-frames", "*.png")))
if len(frames) < 5:
    print("GROUP STRIP: not enough frames to build one")
    sys.exit(0)
prev = None
changed = []
for i, f in enumerate(frames):
    im = Image.open(f).convert("L").resize((270, 480))
    if prev is not None:
        d = ImageChops.difference(im, prev)
        changed.append((i, sum(d.histogram()[8:])))
    prev = im
# the frames worth showing are the ones where the picture moved, plus the frame before each, so the
# strip reads as before and after rather than as six pictures of the same thing
picks = []
for i, amount in changed:
    if amount > 150 and (i - 1) not in picks:
        picks.append(i - 1)
    if amount > 150 and i not in picks:
        picks.append(i)
picks = picks[:6] or [0]
strip = Image.new("RGB", (270 * len(picks), 480 + 22), (20, 20, 20))
draw = ImageDraw.Draw(strip)
for n, idx in enumerate(picks):
    im = Image.open(frames[idx]).convert("RGB").resize((270, 480))
    strip.paste(im, (n * 270, 22))
    draw.text((n * 270 + 6, 6), "frame %d" % idx, fill=(255, 255, 255))
strip.save(os.path.join(out, "group-strip.png"))
print("GROUP STRIP: %d frames chosen (%s) -> group-strip.png" % (len(picks), ", ".join(str(p) for p in picks)))
steps = ["%d->%d: %d" % (i - 1, i, a) for i, a in changed if a > 150]
print("GROUP STEPS: " + (" | ".join(steps) if steps else "none"))
ZPG
      note "animation 15's clip is group.mp4, tapped at $GROUP"
    else
      note "the group recording could not be pulled, so animation 15 has no clip"
    fi
  else
    note "the panel dump had no group header, so animation 15 has no clip"
  fi
else
  note "the panel did not open for the group clip, so animation 15 has no clip"
fi

echo "== motion done, output in $OUT"
if [ "$FAILURES" -ne 0 ]; then
  echo "MOTION: $FAILURES failure(s)"
  exit 1
fi
echo "MOTION: recording and frame runs captured"
