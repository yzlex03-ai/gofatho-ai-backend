#!/usr/bin/env bash
# Starts the finished app on an Android emulator, opens every tab and takes a picture of each.
# Fails if the app does not start, closes by itself or reports an error.
# Usage: scripts/try_on_emulator.sh <app.apk> <folder for the pictures>
set -euo pipefail

APK="$1"
OUT="$2"
APP=et.gofazone.gofatho_ai
mkdir -p "$OUT"

timeout 300 adb wait-for-device
timeout 300 bash -c 'until [ "$(adb shell getprop sys.boot_completed | tr -d "\r")" = 1 ]; do sleep 3; done'
adb shell input keyevent 82
adb install "$APK"
adb logcat -c
adb shell am start -W -n "$APP/.MainActivity"
sleep 40   # the first start copies the database

size="$(adb shell wm size | tail -1 | grep -oE '[0-9]+x[0-9]+')"
density="$(adb shell wm density | tail -1 | grep -oE '[0-9]+')"
width="${size%x*}"
height="${size#*x}"
# The middle of the tab bar, with either kind of Android navigation below it.
y=$((height - 70 * density / 160))
tab=1
for name in translator dictionary bible chat quiz feedback; do
  adb shell input tap $((width * (2 * tab - 1) / 12)) "$y"
  sleep 6
  adb exec-out screencap -p > "$OUT/$tab-$name.png"
  adb shell uiautomator dump /sdcard/screen.xml > /dev/null
  adb shell cat /sdcard/screen.xml > "$OUT/$tab-$name.xml"
  echo "== $name"
  python3 - "$OUT/$tab-$name.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

for node in ET.parse(sys.argv[1]).iter("node"):
    words = node.get("text") or node.get("content-desc")
    if words:
        print(node.get("bounds"), words.replace("\n", " / ")[:150])
PY
  tab=$((tab + 1))
done

adb logcat -d > "$OUT/log.txt"
adb shell pidof "$APP" || { echo "The app is not running any more."; tail -100 "$OUT/log.txt"; exit 1; }
if grep -E "FATAL EXCEPTION|ANR in $APP|E/flutter|E flutter" "$OUT/log.txt"; then
  echo "The app reported an error."
  exit 1
fi
echo "The app opened all six tabs."
