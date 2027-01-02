#!/usr/bin/env bash
# One clean download, recorded end to end, for a page that shows the product working.
#
# Stills cannot show a download running, so this records the screen with the platform's own recorder:
# the link goes into the app's field, the panel opens, a quality is chosen, DOWNLOAD is pressed, the
# queue row counts up, and the finished card is opened in the shade. Each step prints a timestamp so
# the recording can be cut to the ten seconds that matter instead of shipping forty.
#
# No fixture, no local server: a real public video, and its own title on the row. It is a YouTube
# link, not the Vimeo one the first version used: run 52930801104 opened the panel on that Vimeo link
# and the panel said "No results", so the recording was of a failure and there was no DOWNLOAD to press.
set -u
PKG=com.ak.grab
APK="${1:?usage: app-movie.sh <x86_64 apk>}"
OUT="${OUT:-/tmp/movie}"
mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }
mark() { echo "MARK $1 $(date +%s.%N)" | tee -a "$OUT/marks.txt"; }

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
      adb shell input tap $(( ($1 + $3) / 2 )) $(( $2 + ($4 - $2) / 3 ))
      return 0
    fi
    prev="$cur"
  done
  return 1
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
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5

LINK="https://www.youtube.com/watch?v=dQw4w9WgXcQ"
echo "== the panel, opened and a quality chosen, before anything is recorded"
# The recorder has a hard sixty-second window, and run 52892905766 spent it on onboarding and typing:
# the clip ended just as the panel arrived. Everything before the press happens first now, and the
# recorder only covers the part worth watching.
dump "home"
tap_node "home" "home_link_input" || echo "   the home field was not found"
sleep 2
adb shell input text "$LINK" >/dev/null 2>&1
sleep 2
mark typed
dump "typed"
tap_node "typed" "home_download_button" || adb shell input keyevent KEYCODE_ENTER >/dev/null 2>&1
for i in $(seq 1 14); do
  sleep 2
  dump "panel-$i"
  grep -qE 'text="[0-9]{3,4}p"' "$OUT/panel-$i.xml" 2>/dev/null && break
done
mark panel
sleep 2
# No quality is tapped: on run 52905510579 that tap changed the sheet under the press and the press
# then found no DOWNLOAD button at all. The clip shows the panel, the press and the queue row; which
# quality was chosen is not something a ten-second clip can show anyway.
echo "== recording"
adb shell rm -f /sdcard/movie.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 1080x1920 --bit-rate 8000000 --time-limit 120 /sdcard/movie.mp4 >/dev/null 2>&1 &
REC=$!
sleep 2
mark start
if press_download; then mark pressed; else echo "MOVIE FAIL: DOWNLOAD could not be pressed"; fi
sleep 3
dump "metered"
tap_node "metered" "Download anyway" && mark metered
# Android asks once per install whether the app may show download progress. Until it is answered the
# download does not start, and the recording is of a dialog.
if grep -qE 'text="Allow"' "$OUT/metered.xml" 2>/dev/null; then
  tap_node "metered" "Allow" && mark allowed
  sleep 3
fi
GOT=0
for i in $(seq 1 30); do
  sleep 2
  dump "running-$i"
  if grep -qE 'text="Allow"' "$OUT/running-$i.xml" 2>/dev/null; then
    tap_node "running-$i" "Allow" && mark allowed
    sleep 3
    continue
  fi
  if grep -qE 'text="[^"]*[0-9]{1,3}%' "$OUT/running-$i.xml" 2>/dev/null; then
    if [ "$GOT" = "0" ]; then GOT=1; mark running; fi
  elif [ "$GOT" = "1" ]; then
    mark finished
    break
  fi
  if [ "$i" -gt 40 ]; then break; fi
done
# The clip ends a few seconds after the queue row appears, not at the finished card: a 4K file takes
# minutes to land and the ten seconds that show the app working are the press and the row counting.
sleep 4
mark end
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
wait $REC 2>/dev/null || true
sleep 3
adb pull /sdcard/movie.mp4 "$OUT/movie.mp4" 2>&1 | tail -2
ls -l "$OUT/movie.mp4" 2>/dev/null || echo "MOVIE FAIL: no recording was pulled"
ffprobe -v error -show_entries format=duration,size -show_entries stream=width,height,r_frame_rate -of default=nw=1 "$OUT/movie.mp4" 2>/dev/null | tee "$OUT/movie-probe.txt" || true
grep -E "^MARK" "$OUT/marks.txt" 2>/dev/null || true
