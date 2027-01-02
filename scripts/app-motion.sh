#!/usr/bin/env bash
# One run, many clips: the animations that are judged by watching them, each recorded on its own so
# a clip is the movement and not the five seconds of thumb-twiddling either side of it.
#
# Every segment below starts the platform recorder, does one thing, stops the recorder and pulls the
# file as clip-<name>.mp4, so a segment that goes wrong costs its own clip and nothing else. The run
# prints SEGMENT lines that name what was recorded and what was not.
#
# No fixture and no local server: real links, real files, and the app's own text on the screen.
set -u
PKG=com.ak.grab
APK="${1:?usage: app-motion.sh <x86_64 apk>}"
OUT="${OUT:-/tmp/motion-clips}"
mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }
mark() { echo "MARK $1 $(date +%s.%N)" | tee -a "$OUT/marks.txt"; }
seg_fail() { echo "SEGMENT $1 FAIL: $2"; }

# tap_node <dump-name> <pattern>: tap the centre of the first node whose id, text or description
# contains the pattern. A node with no area is skipped, because a collapsed node's centre is not a
# place a finger can land.
tap_node() {
  local file="$OUT/$1.xml" pat="$2" coords
  coords=$(python3 - "$file" "$pat" <<'PYX'
import re, sys
try:
    data = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
except OSError:
    sys.exit(0)
pat = sys.argv[2]
# An exact field wins over one that merely contains the words. "Audio" is inside "Video with audio,
# best available", and a matcher that takes the first containing node presses the wrong row and then
# reports success. The containing match is still used when it is the only one, and it says so.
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
    if x2 - x1 <= 4 or y2 - y1 <= 4:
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

node_bounds() {
  python3 - "$OUT/$1.xml" "$2" <<'PYX'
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
            print(' '.join(b.groups()))
        break
PYX
}

# hold_node <dump-name> <pattern> <milliseconds>: press and keep pressing, which is the only way the
# recorder can show a press that lifts a row and settles it. A tap is one frame.
hold_node() {
  local file="$OUT/$1.xml" pat="$2" ms="${3:-900}" b
  b=$(node_bounds "$1" "$pat")
  [ -n "$b" ] || return 1
  set -- $b
  adb shell input swipe $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )) $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )) "$ms"
}

# record <name> <seconds> <command...>: record the screen for the given time while the command runs,
# then pull the clip. The recorder is stopped early with SIGINT so the file is finalised cleanly.
record() {
  local name="$1" secs="$2"; shift 2
  adb shell rm -f "/sdcard/clip-$name.mp4" >/dev/null 2>&1 || true
  adb shell screenrecord --size 1080x1920 --bit-rate 8000000 --time-limit 180 "/sdcard/clip-$name.mp4" >/dev/null 2>&1 &
  local rec=$!
  sleep 2
  mark "$name-start"
  "$@"
  mark "$name-end"
  sleep 1
  adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
  wait $rec 2>/dev/null || true
  sleep 3
  adb pull "/sdcard/clip-$name.mp4" "$OUT/clip-$name.mp4" >/dev/null 2>&1
  if [ -s "$OUT/clip-$name.mp4" ]; then
    echo "SEGMENT $name OK $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT/clip-$name.mp4" 2>/dev/null)"
  else
    seg_fail "$name" "no recording was pulled"
  fi
}

wait_for() {
  local name="$1" pat="$2" tries="${3:-10}"
  local i
  for i in $(seq 1 "$tries"); do
    sleep 2
    dump "$name-$i"
    if grep -q "$pat" "$OUT/$name-$i.xml" 2>/dev/null; then return 0; fi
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
adb shell pm clear "$PKG" >/dev/null 2>&1 || true
prepare_permissions
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
sleep 3
adb shell wm size | tr -d '\r' | tee "$OUT/size.txt"

# ---- 11: the onboarding dots travel between pages
# The dots only exist on the first-run screens, so this is the first thing that happens after the
# clear and the recorder is already running when the app starts.
echo "== segment dots"
record dots 26 bash -c '
  adb shell am start -n com.ak.grab/.MainActivity >/dev/null 2>&1
  sleep 7
  adb shell input swipe 900 1200 200 1200 320
  sleep 3
  adb shell input swipe 900 1200 200 1200 320
  sleep 3
  adb shell input swipe 200 1200 900 1200 320
  sleep 3
' || seg_fail dots "the recorder did not run"

echo "== finish onboarding"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 1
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

# ---- 3: the tab icon flips like a pixel block
echo "== segment tabs"
record tabs 22 bash -c '
  dump=tabs
  tap() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/t.xml; }
  tap; python3 - /tmp/t.xml historyFragment <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    if sys.argv[2] in " ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t)):
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b: print(" ".join(b.groups())); break
PYX
  read -r x1 y1 x2 y2 < /tmp/c.txt && adb shell input tap $(( (x1+x2)/2 )) $(( (y1+y2)/2 ))
  sleep 4
  tap; python3 - /tmp/t.xml homeFragment <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    if sys.argv[2] in " ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t)):
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b: print(" ".join(b.groups())); break
PYX
  read -r x1 y1 x2 y2 < /tmp/c.txt && adb shell input tap $(( (x1+x2)/2 )) $(( (y1+y2)/2 ))
  sleep 4
' || seg_fail tabs "the recorder did not run"

# ---- 5 and 15: the panel opens, the ring stops spinning, and a group opens and closes with height
echo "== the panel, before recording"
dump "home"
tap_node "home" "home_link_input" || echo "   the home field was not found"
sleep 2
adb shell input text "https://www.youtube.com/watch?v=dQw4w9WgXcQ" >/dev/null 2>&1
sleep 2
tap_node "home" "home_download_button" || adb shell input keyevent KEYCODE_ENTER >/dev/null 2>&1
wait_for panel 'text="[0-9]{3,4}p"' 14 || echo "   the panel did not fill with formats"

echo "== segment groups"
record groups 26 bash -c '
  d() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/g.xml; }
  hit() { python3 - /tmp/g.xml "$1" <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    if sys.argv[2] in " ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t)):
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b:
            x1,y1,x2,y2=map(int,b.groups())
            if x2-x1>4 and y2-y1>4: print((x1+x2)//2,(y1+y2)//2); break
PYX
  }
  d; hit "Video"; read -r x y < /tmp/c.txt && adb shell input tap $x $y; sleep 3
  d; hit "Video"; read -r x y < /tmp/c.txt && adb shell input tap $x $y; sleep 3
' || seg_fail groups "the recorder did not run"

# ---- 10: the More row arrow nudges on press
echo "== segment arrow"
tap_node "panel-1" "More" || tap_node "home" "More" || echo "   no More button in the panel"
sleep 3
dump "more-sheet"
record arrow 14 bash -c '
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/m.xml
  python3 - /tmp/m.xml <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
rows=[]
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    f=" ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t))
    b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
    if b and ("option" in f or "row" in f or "sheet" in f):
        x1,y1,x2,y2=map(int,b.groups())
        if y2-y1>60 and x2-x1>400: rows.append((x1,y1,x2,y2))
if rows:
    x1,y1,x2,y2=rows[0]
    print((x1+x2)//2,(y1+y2)//2)
PYX
  read -r x y < /tmp/c.txt && adb shell input swipe $x $y $x $y 1100
  sleep 2
' || seg_fail arrow "the recorder did not run"
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
sleep 2

# ---- a small download, so the queue, the finished row and a file to delete exist
echo "== a small file to finish"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 4
dump "home2"
tap_node "home2" "home_link_input" || echo "   the home field was not found"
sleep 2
adb shell input text "https://www.youtube.com/watch?v=dQw4w9WgXcQ" >/dev/null 2>&1
sleep 2
tap_node "home2" "home_download_button" || adb shell input keyevent KEYCODE_ENTER >/dev/null 2>&1
wait_for panel2 'text="[0-9]{3,4}p"' 14 || echo "   the panel did not fill with formats"
tap_node "panel2" "144p" || tap_node "panel2" "Audio" || echo "   no small quality found"
sleep 3
dump "panel3"
press_download() {
  local prev="" cur="" i
  for i in $(seq 1 10); do
    sleep 2
    dump "press-$i"
    cur=$(node_bounds "press-$i" 'DOWNLOAD')
    if [ -n "$cur" ] && [ "$cur" = "$prev" ]; then
      set -- $cur
      adb shell input tap $(( ($1 + $3) / 2 )) $(( $2 + ($4 - $2) / 3 ))
      return 0
    fi
    prev="$cur"
  done
  return 1
}

# ---- 8: a pressed queue row lifts and settles; ---- 13: the row snaps full and slides out
echo "== segment queue"
adb shell rm -f /sdcard/clip-queue.mp4 >/dev/null 2>&1 || true
adb shell screenrecord --size 1080x1920 --bit-rate 8000000 --time-limit 180 /sdcard/clip-queue.mp4 >/dev/null 2>&1 &
QUEUE_REC=$!
sleep 2
mark queue-start
press_download && mark pressed || echo "   DOWNLOAD could not be pressed"
sleep 3
dump "after-press"
tap_node "after-press" "Download anyway" && mark metered
if grep -qE 'text="Allow"' "$OUT/after-press.xml" 2>/dev/null; then tap_node "after-press" "Allow"; fi
# Hold the row once it exists, so the lift is inside the recording.
for i in $(seq 1 6); do
  sleep 2
  dump "row-$i"
  if grep -qE '[0-9]{1,3}%' "$OUT/row-$i.xml" 2>/dev/null; then
    hold_node "row-$i" "%" 1200 && mark held
    break
  fi
done
for i in $(seq 1 12); do
  sleep 2
  dump "done-$i"
  grep -qE 'Saved to|Completed' "$OUT/done-$i.xml" 2>/dev/null && { mark finished; break; }
done
sleep 3
mark queue-end
wait $QUEUE_REC 2>/dev/null || true
adb shell pkill -INT screenrecord >/dev/null 2>&1 || true
sleep 3
adb pull "/sdcard/clip-queue.mp4" "$OUT/clip-queue.mp4" >/dev/null 2>&1
if [ -s "$OUT/clip-queue.mp4" ]; then
  echo "SEGMENT queue OK $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT/clip-queue.mp4" 2>/dev/null)"
else
  seg_fail queue "no recording was pulled"
fi

# ---- 2 and 7: a delete collapses the row and the total counts down
echo "== segment delete"
tap_node "done-12" "moreFragment" || tap_node "done-12" "More" || echo "   no More tab"
sleep 3
dump "more"
tap_node "more" "Storage" || echo "   no Storage row"
sleep 4
dump "storage"
record delete 24 bash -c '
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/s.xml
  python3 - /tmp/s.xml <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    if "storage_list" in " ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t)):
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b:
            x1,y1,x2,y2=map(int,b.groups())
            print((x1+x2)//2, y1+60); break
PYX
  read -r x y < /tmp/c.txt && adb shell input swipe $x $y $x $y 1200
  sleep 3
' || seg_fail delete "the recorder did not run"
dump "delete-hold"
tap_node "delete-hold" "Delete" || echo "   no Delete in the row menu"
sleep 3
dump "confirm"
tap_node "confirm" "Delete" || echo "   no confirmation to press"
sleep 2

# ---- 4: a failure blinks once in yellow
echo "== segment fail"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5
dump "fail-home"
record fail 22 bash -c '
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/f.xml
  python3 - /tmp/f.xml <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    if "home_link_input" in " ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t)):
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b:
            x1,y1,x2,y2=map(int,b.groups())
            print((x1+x2)//2,(y1+y2)//2); break
PYX
  read -r x y < /tmp/c.txt && adb shell input tap $x $y
  sleep 2
  adb shell input text "https://example.com/not-a-video" >/dev/null 2>&1
  sleep 2
  adb shell input keyevent KEYCODE_ENTER
  sleep 10
' || seg_fail fail "the recorder did not run"

# ---- 12: settings search results stagger in
echo "== segment search"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5
dump "s-home"
tap_node "s-home" "moreFragment" || tap_node "s-home" "More" || echo "   no More tab"
sleep 3
dump "s-more"
tap_node "s-more" "Settings" || echo "   no Settings row"
sleep 4
dump "settings"
record search 22 bash -c '
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > /tmp/q.xml
  python3 - /tmp/q.xml <<PYX > /tmp/c.txt
import re,sys
d=open(sys.argv[1],encoding="utf-8",errors="ignore").read()
for m in re.finditer(r"<node[^>]*>", d):
    t=m.group(0)
    f=" ".join(re.findall(r"(?:resource-id|text|content-desc)=\"([^\"]*)\"", t))
    if "search" in f.lower():
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", t)
        if b:
            x1,y1,x2,y2=map(int,b.groups())
            if x2-x1>200 and y2-y1>40: print((x1+x2)//2,(y1+y2)//2); break
PYX
  read -r x y < /tmp/c.txt && adb shell input tap $x $y
  sleep 2
  for c in t h e m e; do adb shell input text "$c"; sleep 0.6; done
  sleep 4
' || seg_fail search "the recorder did not run"

echo "== clips"
ls -l "$OUT"/clip-*.mp4 2>/dev/null || echo "MOTION FAIL: no clips"
grep -E "^MARK|^SEGMENT" "$OUT/marks.txt" 2>/dev/null || true
