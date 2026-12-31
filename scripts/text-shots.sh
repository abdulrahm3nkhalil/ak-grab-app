#!/usr/bin/env bash
# The screens whose words changed, photographed, so he can look at them instead of reading a list.
#
# One picture per place the text is visible: the panel's More options line, the cut sheet saying it
# could not read a link's length, a delete dialog, the More screen, and the app's own notification
# channels in Android's settings. Nothing here asserts anything about the app; it is evidence for a
# wording change, so every failure is a missing picture and never a red build.
set -u
PKG=com.ak.grab
APK="${1:?usage: text-shots.sh <x86_64 apk>}"
OUT="${OUT:-/tmp/text-shots}"
mkdir -p "$OUT"
adb() { command timeout 90 adb "$@"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" || true; echo "   shot $1.png $(stat -c%s "$OUT/$1.png" 2>/dev/null || echo 0) bytes"; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true; }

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
# Android asks once per install whether the app may show download progress, and its dialog is not in
# a uiautomator dump, so tapping "Allow" by text never worked: run 52883684028 photographed the dialog
# twice more. Granting the permission up front means the question is never asked.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell wm size 1080x1920 >/dev/null 2>&1 || true
adb shell wm density 420 >/dev/null 2>&1 || true
sleep 3
adb shell dumpsys package "$PKG" | grep -m1 versionName | tr -d '\r' | tee "$OUT/version.txt"

echo "== past the first-run screens"
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
for i in $(seq 1 10); do
  dump "onboarding-$i"
  if grep -q 'home_link_input\|home_card' "$OUT/onboarding-$i.xml" 2>/dev/null; then break; fi
  tap_node "onboarding-$i" "Skip" || tap_node "onboarding-$i" "NEXT" || tap_node "onboarding-$i" "CONTINUE" || tap_node "onboarding-$i" "GET STARTED" || adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 3
done

echo "== 1. the panel's More options line"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://vimeo.com/76979871" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
for i in $(seq 1 14); do
  sleep 3
  dump "panel-$i"
  grep -q 'design_bottom_sheet' "$OUT/panel-$i.xml" 2>/dev/null && break
done
sleep 3
# the More options line sits at the bottom of the list and is half under the button until the list is
# nudged up, so the picture is taken after the nudge
adb shell input swipe 540 1450 540 1150 300 >/dev/null 2>&1 || true
sleep 2
shot 01-panel-more-options-line
dump "01-panel"

echo "== 2. the cut sheet when it cannot read a link's length"
# the panel's More options, then Cut and crop: the same path the crash was reported on
if tap_node "01-panel" "More options"; then
  sleep 4
  dump "more-options"
  if tap_node "more-options" "Cut and crop"; then
    sleep 6
    dump "cut"
    shot 02-cut-failure-line
  fi
fi
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
sleep 2

echo "== 3. a delete dialog"
# The library only offers a row to delete once something has been downloaded, and run 52883684028
# photographed the empty More screen twice because of it. So one small file is downloaded first: the
# panel from step 1 is still open, its DOWNLOAD is pressed, and the row appears in the library.
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -a android.intent.action.SEND -t text/plain \
  --es android.intent.extra.TEXT "https://vimeo.com/76979871" \
  -n "$PKG/.receiver.ShareActivity" >/dev/null 2>&1
for i in $(seq 1 14); do
  sleep 3
  dump "dl-panel-$i"
  grep -q 'design_bottom_sheet' "$OUT/dl-panel-$i.xml" 2>/dev/null && break
done
sleep 3
PRESSED=0
for i in $(seq 1 8); do
  dump "dl-press-$i"
  if tap_node "dl-press-$i" "text=\"DOWNLOAD\"" || tap_node "dl-press-$i" "DOWNLOAD"; then PRESSED=1; break; fi
  sleep 2
done
echo "   pressed DOWNLOAD: $PRESSED"
for i in $(seq 1 40); do
  sleep 5
  dump "dl-wait-$i"
  if ! grep -qE 'text="[0-9]{1,3}%' "$OUT/dl-wait-$i.xml" 2>/dev/null; then break; fi
done
sleep 4
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 4
dump "library-nav"
tap_node "library-nav" "Library" || true
sleep 4
dump "library"
tap_node "library" "More options" || tap_node "library" "⋮" || true
sleep 3
dump "row-menu"
tap_node "row-menu" "Delete" || tap_node "row-menu" "DELETE" || true
sleep 3
dump "delete-dialog"
shot 03-delete-dialog
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1

echo "== 4. the More screen"
adb shell am force-stop "$PKG" >/dev/null 2>&1
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5
dump "more-nav"
tap_node "more-nav" "More" || true
sleep 4
dump "more-screen"
shot 04-more-screen

echo "== 5. the app's notification channels, in Android's own settings"
adb shell am start -a android.settings.APP_NOTIFICATION_SETTINGS \
  --es android.provider.extra.APP_PACKAGE "$PKG" >/dev/null 2>&1
sleep 5
dump "channels"
shot 05-notification-channels
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1

echo "== what is in the folder"
for f in 01-panel-more-options-line 02-cut-failure-line 03-delete-dialog 04-more-screen 05-notification-channels; do
  if [ -s "$OUT/$f.png" ]; then echo "   $f.png $(stat -c%s "$OUT/$f.png") bytes"; else echo "   MISSING $f.png"; fi
done
