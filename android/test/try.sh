#!/usr/bin/env bash
# Tries the app on the Android that adb is connected to (as root).   try.sh APK [PACKAGE]
# PACKAGE org.blender.blender is the port this is made from, which has no StartActivity.
set -u
here=$(cd "$(dirname "$0")" && pwd)
apk=$1 id=${2:-org.mcos.blender}
files=/data/data/$id/files
mkdir -p screens
fail=0
bad() { echo "FAILED: $*"; fail=1; }
sh_() { timeout 60 adb shell "$@" | tr -d '\r'; }
shot() { timeout 60 adb exec-out screencap -p > "screens/$1.png" || true; }
tap() { # the button with this text
  timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  at=$(sh_ cat /sdcard/ui.xml | python3 -c '
import re, sys
m = re.search(r"text=\"%s\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"" % re.escape(sys.argv[1]), sys.stdin.read())
if m: a, b, c, d = map(int, m.groups()); print((a + c) // 2, (b + d) // 2)' "$1")
  [ -n "$at" ] && sh_ input tap $at
}
finish() {
  timeout 60 adb logcat -d > screens/logcat.txt
  # (Blender's own log first; then what Android says about a crash)
  grep -E " blender *:|bl_android" screens/logcat.txt | cut -c1-260 | (head -60; echo ...; tail -60)
  grep -E "AndroidRuntime|DEBUG  |ActivityManager.*$id|lowmemory|berberis|ndk_translation|libc  " screens/logcat.txt | cut -c1-240 | tail -80
}
trap finish EXIT

for _ in $(seq 20); do
  timeout 20 adb root >/dev/null 2>&1; timeout 60 adb wait-for-device; sleep 2
  [ "$(sh_ id -u)" = 0 ] && break
done
sh_ getprop ro.product.cpu.abilist; sh_ getprop ro.build.version.release; sh_ cmd gpu vkjson 2>/dev/null | grep -m3 -E '"(deviceName|apiVersion|driverVersion)"'
sh_ settings put global hide_error_dialogs 1 >/dev/null
sh_ settings put secure immersive_mode_confirmations confirmed >/dev/null
timeout 600 adb install -r "$apk" || { bad install; exit 1; }
adb logcat -c

if [ "$id" = org.mcos.blender ]; then
  sh_ am start -W -n "$id/org.blender.blender.StartActivity"
  sleep 1; shot 1-unpacking
  for _ in $(seq 90); do tap "Not now" && break; sleep 2; done
  sleep 3
  sh_ "test -e $files/blender/5.3/.installed-5.3" && echo "ok: unpacked" || bad "Blender's files weren't unpacked"
  sh_ am force-stop "$id"
  # Now with the switch on, the way someone who tapped Continue has it; the ask must be gone.
  sh_ rm -f "$files/starting"
  sh_ rm -rf "/data/data/$id/shared_prefs"
fi
sh_ appops set "$id" MANAGE_EXTERNAL_STORAGE allow
owner=$(sh_ stat -c %u "/data/data/$id")
sh_ mkdir -p "$files"
adb push "$here/check.py" /data/local/tmp/check.py >/dev/null
sh_ "cp /data/local/tmp/check.py $files/check.py; echo --python $files/check.py > $files/blender_args.txt; chown $owner:$owner $files $files/check.py $files/blender_args.txt; restorecon -R $files"
first=StartActivity; [ "$id" = org.mcos.blender ] || first=BlenderActivity
sh_ am start -W -n "$id/org.blender.blender.$first"
for i in $(seq 120); do
  sleep 10
  [ "$i" = 3 ] && shot 2-started
  sh_ "test -e $files/check.json" && [ -n "$(sh_ "cat $files/view.json 2>/dev/null")" ] && break
  [ -n "$(sh_ pidof "$id")" ] || { bad "Blender closed"; exit 1; }
done
shot 3-blender
sh_ cat "$files/check.json" | python3 -c '
import json, sys
steps = json.load(sys.stdin)
for name, r in steps.items():
    print(name, "ok" if r["ok"] else "FAILED", r.get("value", r.get("error")), r.get("seconds", ""))
sys.exit(not all(r["ok"] for r in steps.values()))' || bad "not everything works in Blender"
if [ "$id" = org.mcos.blender ]; then
  sh_ "test -e $files/starting" && bad "Blender doesn't say that it started"
  before=$(sh_ cat "$files/view.json"); echo "$before"
  size=$(sh_ wm size | grep -oE '[0-9]+x[0-9]+' | tail -1); w=${size#*x} h=${size%x*}  # (it lies on its side)
  sh_ input swipe $((w * 35 / 100)) $((h / 2)) $((w * 55 / 100)) $((h * 60 / 100)) 1500
  sleep 6
  after=$(sh_ cat "$files/view.json"); echo "$after"
  python3 -c '
import json, sys
a, b = (json.loads(x)["turn"] for x in sys.argv[1:])
sys.exit(max(abs(x - y) for x, y in zip(a, b)) < 0.01)' "$before" "$after" && echo "ok: one finger turns the view" || bad "one finger doesn't turn the view"
  shot 4-turned
fi
exit $fail
