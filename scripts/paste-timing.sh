#!/usr/bin/env bash
# How long the paste path takes, next to the share path.
#
# He copies a link, opens the app and pastes it: about twenty seconds pass before anything useful is
# on the screen. The share path opens the panel at once and fills the quality list in afterwards. This
# script puts the same URL through both ways and prints two numbers for each, so a change can be
# measured instead of argued about: the time to the first row on the panel, and the time to a
# selectable quality.
set -u
APK="${1:?the apk to measure}"
OUT="${OUT:-emulator-out}"
PKG=com.ak.grab
mkdir -p "$OUT"

echo "== waiting for the device"
adb wait-for-device
for i in $(seq 1 60); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 5
done

# a phone's size, so the field and the button are where a phone has them
adb shell wm size 1080x1920 || true
adb shell wm density 420 || true
sleep 2

echo "== a fixture of its own, so the link is the same one every run"
command -v ffmpeg >/dev/null 2>&1 || sudo apt-get install -y ffmpeg >/dev/null 2>&1 || true
FIX=$(mktemp -d)
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "testsrc2=size=640x360:rate=15" -f lavfi -i "sine=frequency=330:sample_rate=44100" \
  -t 6 -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac -movflags +faststart \
  "$FIX/paste_source.mp4" > "$OUT/fixture.txt" 2>&1 || true
( cd "$FIX" && python3 -m http.server 8768 > "$OUT/fixture-server.log" 2>&1 & )
sleep 2
URL="http://10.0.2.2:8768/paste_source.mp4"
curl -sf "$URL" -o /dev/null && echo "the fixture answers at $URL" | tee "$OUT/fixture.txt"

echo "== install"
adb install -r "$APK" | tail -2

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null; }

# The panel is on screen when the AUTO section header is there; a quality is selectable when a row
# carries the selected state or the DOWNLOAD button exists. Both are read from the dump, not assumed.
panel_rows() {
  python3 - "$OUT/$1.xml" <<'APROWS'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    print("0 0"); sys.exit(0)
row = 0
selectable = 0
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    label = text.group(1) if text else ""
    if label in ("AUTO · BEST", "VIDEO", "AUDIO ONLY", "DOWNLOAD"):
        row = 1
    if re.search(r'selected="true"', tag) or label == "DOWNLOAD":
        selectable = 1
print(row, selectable)
APROWS
}

# $1 = label, $2 = the command that starts the flow
measure() {
  local label="$1"; shift
  local t0 t_first="" t_select="" i row sel
  t0=$(date +%s%3N)
  "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 40 ]; do
    i=$((i + 1))
    dump "ui-paste-$label-$i"
    read -r row sel <<< "$(panel_rows "ui-paste-$label-$i")"
    if [ "$row" = "1" ] && [ -z "$t_first" ]; then
      t_first=$(( $(date +%s%3N) - t0 ))
      cp "$OUT/ui-paste-$label-$i.xml" "$OUT/ui-paste-$label-first-row.xml"
    fi
    if [ "$sel" = "1" ] && [ -z "$t_select" ]; then
      t_select=$(( $(date +%s%3N) - t0 ))
      cp "$OUT/ui-paste-$label-$i.xml" "$OUT/ui-paste-$label-selectable.xml"
      break
    fi
    sleep 1
  done
  echo "AKPASTE $label first_row_ms=${t_first:-none} selectable_ms=${t_select:-none}" | tee -a "$OUT/paste-timing.txt"
}

echo "== the share path, the one that already feels instant"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
measure share adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "$URL" -n "$PKG/.receiver.ShareActivity"

echo "== the paste path: the link typed into the home field, then its button"
adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 6
# The app comes back on whichever tab it was left on, and the field this case types into lives on
# Home: run 53165740790 measured nothing on this path because the field was not on the screen. The
# Home tab is chosen first, and the dump is retried if the field is still not there.
SIZE=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
W=${SIZE%x*}; H=${SIZE#*x}
adb shell input tap $(( W / 6 )) $(( H - 60 )) >/dev/null 2>&1 || true
sleep 2
dump ui-paste-home
FIELD=$(python3 - "$OUT/ui-paste-home.xml" <<'AFIELD'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'home_link_input' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
AFIELD
)
if [ -n "$FIELD" ]; then
  set -- $FIELD
  adb shell input tap "$1" "$2" >/dev/null 2>&1 || true
  sleep 1
  adb shell input text "$URL" >/dev/null 2>&1 || true
  sleep 1
  dump ui-paste-filled
  BUTTON=$(python3 - "$OUT/ui-paste-filled.xml" <<'ABUTTON'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'home_download_button' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
ABUTTON
)
  if [ -n "$BUTTON" ]; then
    set -- $BUTTON
    measure paste adb shell input tap "$1" "$2"
  else
    echo "AKPASTE paste first_row_ms=none selectable_ms=none  # the download button was not on the screen" | tee -a "$OUT/paste-timing.txt"
  fi
else
  # one more go with the tab chosen again, because a single tap on Home is not always enough after a
  # cold start: the tab strip is drawn before the fragment is
  adb shell input tap $(( W / 6 )) $(( H - 60 )) >/dev/null 2>&1 || true
  sleep 3
  dump ui-paste-home-2
  FIELD=$(python3 - "$OUT/ui-paste-home-2.xml" <<'AFIELD'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'home_link_input' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
AFIELD
)
  if [ -n "$FIELD" ]; then
    set -- $FIELD
    adb shell input tap "$1" "$2" >/dev/null 2>&1 || true
    sleep 1
    adb shell input text "$URL" >/dev/null 2>&1 || true
    sleep 1
    dump ui-paste-filled
    BUTTON=$(python3 - "$OUT/ui-paste-filled.xml" <<'ABUTTON'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
for node in re.finditer(r'<node[^>]*>', data):
    tag = node.group(0)
    if 'home_download_button' in tag:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
ABUTTON
)
    if [ -n "$BUTTON" ]; then
      set -- $BUTTON
      measure paste adb shell input tap "$1" "$2"
    else
      echo "AKPASTE paste first_row_ms=none selectable_ms=none  # the download button was not on the screen" | tee -a "$OUT/paste-timing.txt"
    fi
  else
    echo "AKPASTE paste first_row_ms=none selectable_ms=none  # the home field was not on the screen" | tee -a "$OUT/paste-timing.txt"
  fi
fi

cat "$OUT/paste-timing.txt"
