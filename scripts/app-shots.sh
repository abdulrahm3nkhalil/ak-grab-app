#!/usr/bin/env bash
# Four clean screenshots of the app as it renders, for a page that shows the product.
#
# The rule that shapes this file: nothing in the pictures may look like a test. No fixture names, no
# Big_Buck_Bunny, no local server. The link is a real public video and the file that lands carries
# that video's own title, because the title comes from the source and not from us.
#
# What it cannot do: a YouTube download from a GitHub runner. The runners sit on datacenter IPs that
# YouTube bot-gates, so the panel may never get formats. The script tries YouTube first, then a real
# public Vimeo video, and says in shots.txt which one the pictures came from. That is a fact about
# this machine, not about the app.
set -u
PKG=com.ak.grab
APK="${1:?usage: app-shots.sh <x86_64 apk>}"
OUT="${OUT:-/tmp/shots}"
mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" || true; echo "   shot $1.png $(stat -c%s "$OUT/$1.png" 2>/dev/null || echo 0) bytes"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }

# tap the centre of the first node whose resource-id or text or content-desc matches $2
tap_node() {
  local file="$OUT/$1.xml" pat="$2" coords
  coords=$(python3 - "$file" "$pat" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
pat = sys.argv[2]
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    fields = ' '.join(re.findall(r'(?:resource-id|text|content-desc)="([^"]*)"', tag))
    if pat in fields:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            if x2 > x1 and y2 > y1:
                print((x1 + x2) // 2, (y1 + y2) // 2)
                break
PYX
)
  [ -n "$coords" ] || return 1
  adb shell input tap $coords
  return 0
}

echo "== install"
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$APK" 2>&1 | tail -2 | tee "$OUT/install.txt"
adb shell dumpsys package "$PKG" | grep -m1 versionName | tr -d '\r' | tee "$OUT/version.txt"
adb shell wm size | tr -d '\r' | tee "$OUT/size.txt"

echo "== launch and get past the first-run screens"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
for i in $(seq 1 10); do
  dump "onboarding-$i"
  if grep -q 'search_bar' "$OUT/onboarding-$i.xml" 2>/dev/null; then break; fi
  tap_node "onboarding-$i" "Skip" || tap_node "onboarding-$i" "NEXT" || tap_node "onboarding-$i" "Next" || tap_node "onboarding-$i" "CONTINUE" || tap_node "onboarding-$i" "GET STARTED" || tap_node "onboarding-$i" "DONE" || adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 3
done
sleep 2
# anything the first run puts up that is not the home screen is closed before the first picture
for _ in 1 2 3; do
  dump "pre-home"
  grep -q 'search_bar' "$OUT/pre-home.xml" && break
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

echo "== 2. a real link, and the panel it opens"
YT="https://www.youtube.com/watch?v=dQw4w9WgXcQ"
VIMEO="https://vimeo.com/76979871"
PANEL=0
for LINK in "$YT" "$VIMEO"; do
  echo "   trying $LINK"
  dump "02-before"
  if tap_node "02-before" "search_bar"; then
    sleep 3
    adb shell input text "$LINK" >/dev/null 2>&1
    sleep 2
    adb shell input keyevent KEYCODE_ENTER >/dev/null 2>&1
  else
    adb shell am force-stop "$PKG" >/dev/null 2>&1
    sleep 2
    adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$LINK" -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
  fi
  for i in $(seq 1 12); do
    sleep 5
    dump "02-panel-$i"
    if grep -q 'bottomsheet_download_button' "$OUT/02-panel-$i.xml" 2>/dev/null; then PANEL=1; break; fi
  done
  if [ "$PANEL" = "1" ]; then echo "   the panel opened for $LINK"; echo "$LINK" > "$OUT/link.txt"; break; fi
  echo "   no panel for $LINK after a minute"
done
[ "$PANEL" = "1" ] || { echo "SHOTS FAIL: no link produced a panel, so there is no panel picture"; exit 1; }
# the panel is a sheet that slides: two identical dumps before the picture, and the picture is taken
# on the second one so the sheet is not caught half way up
PREV=""
for i in $(seq 1 8); do
  sleep 2
  dump "02-settle"
  CUR=$(grep -o 'bottomsheet_download_button[^>]*' "$OUT/02-settle.xml" 2>/dev/null | head -1)
  if [ -n "$CUR" ] && [ "$CUR" = "$PREV" ]; then break; fi
  PREV="$CUR"
done
sleep 1
shot 02-panel

echo "== 3. a download running, with the source's own title on it"
# the biggest format the panel offers, so the download is still going when the shutter opens
BIG=$(python3 - "$OUT/02-settle.xml" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
best = None
for m in re.finditer(r'<node[^>]*>', data):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    if not t:
        continue
    txt = t.group(1)
    if re.search(r'\d{3,4}p', txt) and ('MB' in txt or 'GB' in txt):
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            size = 0
            for num, unit in re.findall(r'([\d.]+)\s*(MB|GB)', txt):
                size = max(size, float(num) * (1024 if unit == 'GB' else 1))
            if best is None or size > best[0]:
                best = (size, (x1 + x2) // 2, (y1 + y2) // 2, txt)
if best:
    print(best[1], best[2])
PYX
)
if [ -n "$BIG" ]; then
  echo "   choosing the largest format at $BIG"
  adb shell input tap $BIG
  sleep 2
fi
dump "03-before-press"
PREV=""
for i in $(seq 1 8); do
  sleep 2
  dump "03-settle"
  CUR=$(grep -o 'bottomsheet_download_button[^>]*' "$OUT/03-settle.xml" 2>/dev/null | head -1)
  if [ -n "$CUR" ] && [ "$CUR" = "$PREV" ]; then break; fi
  PREV="$CUR"
done
if tap_node "03-settle" "bottomsheet_download_button"; then
  echo "   pressed DOWNLOAD"
else
  echo "SHOTS FAIL: the DOWNLOAD button could not be pressed"; exit 1
fi
# the queue row carries the percentage: the picture is taken on the first dump that has a number on
# it, not after a fixed sleep
GOT=0
for i in $(seq 1 24); do
  sleep 2
  dump "03-running-$i"
  if grep -qE 'text="[0-9]{1,3}%"|text="[0-9]{1,3} ?%"' "$OUT/03-running-$i.xml" 2>/dev/null; then GOT=1; break; fi
done
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 2
if [ "$GOT" = "1" ]; then
  shot 03-downloading
  echo "   a percentage was on screen when the picture was taken"
else
  shot 03-downloading
  echo "   no percentage appeared in the dump before the picture; 03-downloading.png is what was there"
fi

echo "== 4. the library, after the download has finished"
for i in $(seq 1 40); do
  sleep 5
  dump "04-wait-$i"
  if ! grep -qE 'text="[0-9]{1,3}%"' "$OUT/04-wait-$i.xml" 2>/dev/null; then break; fi
done
sleep 4
# the library is the Downloads tab; its label is the way in
dump "04-nav"
tap_node "04-nav" "Library" || tap_node "04-nav" "Downloads" || tap_node "04-nav" "HISTORY" || true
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
