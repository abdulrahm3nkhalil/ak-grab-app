#!/usr/bin/env bash
# Four clean screenshots of the app as it renders, for a page that shows the product.
#
# The rule that shapes this file: nothing in the pictures may look like a test. No fixture names, no
# Big_Buck_Bunny, no local server. The link is a real public video and the file that lands carries
# that video's own title, because the title comes from the source and not from us.
#
# What it cannot do: a YouTube download from a GitHub runner. The runners sit on datacenter IPs that
# YouTube bot-gates - run 52853272763 tried a real YouTube link and got no formats - so the pictures
# come from a real public Vimeo video, and shots.txt records which link produced them. That is a fact
# about this machine, not about the app.
set -u
PKG=com.ak.grab
APK="${1:?usage: app-shots.sh <x86_64 apk>}"
OUT="${OUT:-/tmp/shots}"
mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" || true; echo "   shot $1.png $(stat -c%s "$OUT/$1.png" 2>/dev/null || echo 0) bytes"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }

# tap the centre of the first node whose resource-id or text or content-desc contains $2
tap_node() {
  local file="$OUT/$1.xml" pat="$2" coords
  coords=$(python3 - "$file" "$pat" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
pat = sys.argv[2]
# An exact field wins over one that merely contains the words: "Audio" is inside "Video with audio,
# best available", and a matcher that takes the first containing node presses the wrong row and then
# reports success. The containing match is used only when it is the only one, and it says so.
exact = None
contains = None
contains_fields = ''
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    fields = ' '.join(re.findall(r'(?:resource-id|text|content-desc)="([^"]*)"', tag))
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    if not (x2 > x1 and y2 > y1):
        continue
    parts = [f.strip() for f in re.findall(r'(?:resource-id|text|content-desc)="([^"]*)"', tag)]
    if any(p.lower() == pat.strip().lower() or p.lower().endswith('/' + pat.strip().lower()) for p in parts):
        if exact is None:
            exact = ((x1 + x2) // 2, (y1 + y2) // 2)
    elif pat in fields and contains is None:
        contains = ((x1 + x2) // 2, (y1 + y2) // 2)
        contains_fields = fields
if exact is not None:
    print(exact[0], exact[1])
elif contains is not None:
    print(contains[0], contains[1])
    print("NOTE: matched %r by substring: %r" % (pat, contains_fields), file=sys.stderr)
PYX
)
  [ -n "$coords" ] || return 1
  adb shell input tap $coords
  return 0
}

# The DOWNLOAD button, pressed where a thumb would: inside the button, above its lower edge, and only
# once two dumps in a row agree that the sheet has stopped moving. A press on the centre of a rising
# sheet lands in the gesture strip at the bottom of the screen and the system takes it.
press_download() {
  local prev="" cur="" i
  for i in $(seq 1 10); do
    sleep 2
    dump "press-$i"
    cur=$(python3 - "$OUT/press-$i.xml" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    if 'text="DOWNLOAD"' not in tag:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if b:
        print(' '.join(b.groups()))
    break
PYX
)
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

# The metered-data question is asked before a download starts on this emulator. Both answers are
# honest; the picture needs the download to happen.
answer_metered() {
  local i
  for i in 1 2 3; do
    dump "metered-$i"
    if tap_node "metered-$i" "Download anyway"; then echo "   answered the metered-data question"; sleep 2; return 0; fi
    if tap_node "metered-$i" "DOWNLOAD ANYWAY"; then echo "   answered the metered-data question"; sleep 2; return 0; fi
    # Android's own question, asked once per install: "Show progress while a download runs?" Until it
    # is answered the download does not start, and run 52874945208 photographed it twice - the two
    # pictures were byte-identical pictures of that dialog.
    if tap_node "metered-$i" "Allow"; then echo "   allowed the progress notification"; sleep 3; return 0; fi
    sleep 2
  done
  return 0
}

# The first-run screens ask for three permissions through system dialogs that a uiautomator dump
# cannot see, so a tap on CONTINUE opens a dialog and the app's screen underneath never moves: run
# 52924682126 sat on "A FEW THINGS FIRST" for the whole recording. All three are granted up front
# instead, which turns every row on that screen to "Allowed" and lets CONTINUE advance.
prepare_permissions() {
  adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
  adb shell dumpsys deviceidle whitelist +"$PKG" >/dev/null 2>&1 || true
  adb shell cmd appops set "$PKG" SCHEDULE_EXACT_ALARM allow >/dev/null 2>&1 || true
}

echo "== install"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" 2>&1 | tail -2 | tee "$OUT/install.txt"
adb shell dumpsys package "$PKG" | grep -m1 versionName | tr -d '\r' | tee "$OUT/version.txt"
# The emulator this job boots is 320x640, which is not a phone anyone owns and leaves the panel with no
# room: on that screen the DOWNLOAD button sat off the bottom in a 320x640 dump and could not be found
# at all. The pictures are taken at a real phone's size instead - 1080x1920 at 420dpi.
# Android asks once per install whether the app may show download progress, and its dialog is not in
# a uiautomator dump, so tapping "Allow" by text never worked: run 52883684028 photographed the dialog
# twice more. Granting the permission up front means the question is never asked.
prepare_permissions
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
sleep 3
adb shell wm size | tr -d '\r' | tee "$OUT/size.txt"

echo "== launch and get past the first-run screens"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
for i in $(seq 1 14); do
  dump "onboarding-$i"
  if grep -q 'home_link_input\|home_card' "$OUT/onboarding-$i.xml" 2>/dev/null; then break; fi
  tap_node "onboarding-$i" "welcome_continue" || tap_node "onboarding-$i" "Skip" || tap_node "onboarding-$i" "NEXT" || tap_node "onboarding-$i" "Next" || tap_node "onboarding-$i" "CONTINUE" || tap_node "onboarding-$i" "GET STARTED" || tap_node "onboarding-$i" "DONE" || adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 3
  # A tap that changes nothing means a system dialog took the touch; the back key closes it.
  dump "onboarding-$i-after"
  if cmp -s <(grep -oE 'text="[^"]*"' "$OUT/onboarding-$i.xml" 2>/dev/null) <(grep -oE 'text="[^"]*"' "$OUT/onboarding-$i-after.xml" 2>/dev/null); then
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
    sleep 2
  fi
done
sleep 2
for _ in 1 2 3; do
  dump "pre-home"
  grep -q 'home_link_input\|search_bar\|home_card' "$OUT/pre-home.xml" && break
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 2
done

echo "== 1. home, nothing queued"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
dump "01-home"
shot 01-home-empty

echo "== 2. a real link in the app's own field, and the panel it opens"
YT="https://www.youtube.com/watch?v=dQw4w9WgXcQ"
VIMEO="https://vimeo.com/76979871"
PANEL=0
for LINK in "$YT" "$VIMEO"; do
  echo "   trying $LINK"
  dump "02-before"
  if tap_node "02-before" "home_link_input"; then
    sleep 3
    adb shell input text "$LINK" >/dev/null 2>&1
    sleep 2
    dump "02-typed"
    tap_node "02-typed" "home_download_button" || adb shell input keyevent KEYCODE_ENTER >/dev/null 2>&1
  else
    adb shell am force-stop "$PKG" >/dev/null 2>&1
    sleep 2
    adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$LINK" -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  fi
  for i in $(seq 1 12); do
    sleep 5
    dump "02-panel-$i"
    if grep -q 'design_bottom_sheet' "$OUT/02-panel-$i.xml" 2>/dev/null && grep -qE 'text="[0-9]{3,4}p"' "$OUT/02-panel-$i.xml" 2>/dev/null; then PANEL=1; break; fi
  done
  if [ "$PANEL" = "1" ]; then echo "   the panel opened with real formats for $LINK"; echo "$LINK" > "$OUT/link.txt"; break; fi
  echo "   no panel with formats for $LINK after a minute"
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 2
done
[ "$PANEL" = "1" ] || { echo "SHOTS FAIL: no link produced a panel with formats"; exit 1; }
# the sheet slides: wait for two identical dumps before the picture
PREV=""
for i in $(seq 1 8); do
  sleep 2
  dump "02-settle"
  CUR=$(grep -o 'face_sections[^>]*' "$OUT/02-settle.xml" 2>/dev/null | head -1)
  if [ -n "$CUR" ] && [ "$CUR" = "$PREV" ]; then break; fi
  PREV="$CUR"
done
# The list ends mid-row: the More options line is half under the button until the list is nudged up,
# and a half-cut row in a product picture reads as a broken screen rather than as a list that scrolls.
adb shell input swipe 540 1450 540 1150 300 >/dev/null 2>&1 || true
sleep 2
shot 02-panel

echo "== 3. a download running, with the source's own title on it"
# The biggest format on the panel, chosen by name: on this runner a 4K YouTube file still lands in a
# few seconds, so the picture has to be taken on the first dump that shows the QUEUE section rather
# than after a fixed wait. Run 52901170213 waited two seconds a poll and photographed the finished
# card twice.
for q in "2160p" "1440p" "1080p"; do
  if tap_node "02-settle" "text=\"$q\""; then echo "   chose $q for the running picture"; break; fi
done
sleep 1
if press_download; then
  answer_metered
else
  echo "SHOTS FAIL: the DOWNLOAD button could not be pressed"; exit 1
fi
# A burst of pictures with no dumps between them: a 4K YouTube file lands in a few seconds on this
# runner and a dump costs one to two of them, so the frame that has the queue row on it is chosen from
# the burst afterwards rather than waited for.
( for i in $(seq 1 12); do adb exec-out screencap -p > "$OUT/03-burst-$i.png" 2>/dev/null; sleep 0.4; done ) &
BURST=$!
GOT=0
for i in $(seq 1 40); do
  dump "03-running-$i"
  if grep -qE 'text="Allow"' "$OUT/03-running-$i.xml" 2>/dev/null; then
    tap_node "03-running-$i" "Allow" && echo "   allowed the progress notification on poll $i"
    sleep 2
    continue
  fi
  if grep -qE 'text="QUEUE"' "$OUT/03-running-$i.xml" 2>/dev/null; then
    GOT=1
    echo "   the QUEUE section is up on poll $i; taking the picture now"
    shot 03-downloading
    break
  fi
  sleep 1
done
if [ "$GOT" != "1" ]; then
  shot 03-downloading
  echo "   no QUEUE section appeared before the picture; 03-downloading.png is what was on the screen"
fi
wait $BURST 2>/dev/null || true
echo "   burst: $(ls "$OUT"/03-burst-*.png 2>/dev/null | wc -l) frames kept for picking the running one"


echo "== 4. the library, after the download has finished"
for i in $(seq 1 40); do
  sleep 5
  dump "04-wait-$i"
  if ! grep -qE 'text="QUEUE"' "$OUT/04-wait-$i.xml" 2>/dev/null; then break; fi
done
sleep 5
dump "04-nav"
tap_node "04-nav" "Library" || true
sleep 4
dump "04-library"
shot 04-library

echo "== what is in the pictures"
for f in 01-home-empty 02-panel 03-downloading 04-library; do
  if [ -s "$OUT/$f.png" ]; then echo "   $f.png $(stat -c%s "$OUT/$f.png") bytes"; else echo "SHOTS FAIL: $f.png is missing or empty"; fi
done
cat > "$OUT/shots.txt" <<TXT
link: $(cat "$OUT/link.txt" 2>/dev/null)
version: $(cat "$OUT/version.txt" 2>/dev/null)
screen: $(cat "$OUT/size.txt" 2>/dev/null)
TXT
cat "$OUT/shots.txt"
