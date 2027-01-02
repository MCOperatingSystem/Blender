#!/usr/bin/env bash
# Tries the app on the Android that adb is connected to (as root).   try.sh APK runs|cant
set -u
here=$(cd "$(dirname "$0")" && pwd)
apk=$1 id=org.mcos.blender
files=/data/data/$id/files
mkdir -p screens
fail=0
bad() { echo "FAILED: $*"; fail=1; }
sh_() ( set -o pipefail; timeout 60 adb shell "$@" | tr -d '\r' ) # (ends the way the command did)
shot() { timeout 60 adb exec-out screencap -p > "screens/$1.png" || true; }
tap() { # the button with this text
  timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  at=$(sh_ cat /sdcard/ui.xml | python3 -c '
import re, sys
m = re.search(r"text=\"%s\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"" % re.escape(sys.argv[1]), sys.stdin.read())
if m: a, b, c, d = map(int, m.groups()); print((a + c) // 2, (b + d) // 2)' "$1")
  [ -n "$at" ] && sh_ input tap $at
}
others() { # closes the box about another app that hangs, such as the home screen right after starting up
  sh_ dumpsys window | grep "Application Not Responding: " | grep -qv "$id" || return 0
  echo "(another app hangs; closing it)"; tap "Close app"; sleep 2
}
showing() { sh_ dumpsys activity activities | grep -q "ResumedActivity.*$id"; }
pid_() { sh_ ps -A -o UID,PID,NAME | awk -v u="$owner" '$1 == u {print $2; exit}'; } # (pidof doesn't find it)
busy() { # what Blender is doing, for when it takes too long
  pid=$(pid_); echo "--- after $((i * 10)) seconds, process $pid, its threads by processor time"
  sh_ dumpsys window | grep -m2 -E "mCurrentFocus|mFocusedApp"
  sh_ top -H -b -n 1 -p "$pid" | head -25
  sh_ "for t in /proc/$pid/task/*; do s=\$(cut -d' ' -f3 \$t/stat); [ \$s = D ] || [ \$s = R ] && { echo \$t \$s \$(cat \$t/wchan); cat \$t/stack; cat \$t/syscall; }; done 2>&1" | head -60
  sh_ debuggerd -b "$pid" > "screens/stacks-$i.txt"; grep -A14 -E 'sysTid=|^"' "screens/stacks-$i.txt" | cut -c1-200 | head -${1:-120}
}
finish() {
  for f in screens/*.png; do # (as text in the log, for reading them where artifacts can't be downloaded)
    ffmpeg -loglevel error -y -i "$f" -vf scale=400:-1 -q:v 4 small.jpg </dev/null && echo "PICTURE $(sh_ getprop ro.build.version.sdk)-$(basename "$f" .png) $(base64 -w0 small.jpg)"
  done
  timeout 60 adb logcat -d -b main,system,crash,events > screens/logcat.txt
  # (everything Blender's process logged; then what Android says about a crash)
  p=$(sed -nE 's/.*ActivityManager: Start proc ([0-9]+):org.mcos.blender.*/\1/p' screens/logcat.txt | tail -1)
  awk -v p="${p:-none}" '$3 == p' screens/logcat.txt |
    grep -vE "Access denied finding|Unknown function is used|HostConnection|auditd|avc: |ALSOFT|AudioStream|wm_on_" > screens/blender.txt
  if [ "$(wc -l < screens/blender.txt)" -gt 500 ]; then
    head -250 screens/blender.txt; echo ...; tail -250 screens/blender.txt
  else cat screens/blender.txt; fi | cut -c1-300
  grep "blender : crash" screens/logcat.txt | python3 "$here/crash.py" "$(dirname "$apk")/functions.txt.gz"
  echo "--- graphics calls this emulated phone doesn't have"
  grep -o "vkGetDeviceProcAddr: .*" screens/logcat.txt | sort -u | cut -d' ' -f2 | tr '\n' ' ' | cut -c1-16000; echo
  for f in $(sh_ ls /data/anr | head -3); do # (when Blender didn't react: what its screen waited for, and Blender itself)
    sh_ cat "/data/anr/$f" > "screens/$f.txt"; echo "--- didn't react: $f"
    grep -m1 "^Subject" "screens/$f.txt"
    for t in main SDLThread; do grep -m3 -A32 "^\"$t" "screens/$f.txt" | cut -c1-200; done
  done
  grep -E "Config changes|wm_relaunch|wm_finish|wm_destroy" screens/logcat.txt | cut -c1-240 | tail -20
  grep -E "AndroidRuntime|DEBUG  |ActivityManager.*$id|lowmemory|F libc" screens/logcat.txt | cut -c1-240 | tail -80
}
trap finish EXIT

for _ in $(seq 20); do
  timeout 20 adb root >/dev/null 2>&1; timeout 60 adb wait-for-device; sleep 2
  [ "$(sh_ id -u)" = 0 ] && break
done
sh_ "ls /vendor/lib64/hw/vulkan*; getprop | grep -E 'hardware.(vulkan|egl)|gfxstream'"
sh_ getprop ro.product.cpu.abilist; sh_ getprop ro.build.version.release; sh_ cmd gpu vkjson 2>/dev/null | grep -m3 -E '"(deviceName|apiVersion|driverVersion)"'
echo "the graphics chip's extensions: $(sh_ cmd gpu vkjson 2>/dev/null | grep -oE 'VK_(KHR|EXT)_[a-z0-9_]+' | sort -u | tr '\n' ' ')"
sh_ settings put secure immersive_mode_confirmations confirmed >/dev/null
others
timeout 600 adb install -r "$apk" || { bad install; exit 1; }
adb logcat -c
sh_ setprop debug.blender.log 1  # (Blender logs what it draws)

sh_ am start -W -n "$id/org.blender.blender.StartActivity"
sleep 1; shot 1-unpacking
for _ in $(seq 90); do others; tap "Not now" && break; sleep 2; done
sleep 3
sh_ "test -e $files/.extract_stamp" && echo "ok: unpacked" || bad "Blender's files weren't unpacked"
sh_ am force-stop "$id"
# Now with the switch on, the way someone who tapped Continue has it; the ask must be gone.
sh_ rm -f "$files/starting"
sh_ rm -rf "/data/data/$id/shared_prefs"
sh_ appops set "$id" MANAGE_EXTERNAL_STORAGE allow
owner=$(sh_ stat -c %u "/data/data/$id")
sh_ mkdir -p "$files"
adb push "$here/check.py" /data/local/tmp/check.py >/dev/null
sh_ "cp /data/local/tmp/check.py $files/check.py; echo --log \"*\" --log-level info --python $files/check.py > $files/blender_args.txt; chown $owner:$owner $files $files/check.py $files/blender_args.txt; restorecon -R $files"
sh_ am start -W -n "$id/org.blender.blender.StartActivity"
if [ "${2:-}" = cant ]; then # (a graphics chip that Blender can't use)
  for _ in $(seq 20); do
    sleep 5; others; timeout 90 adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    sh_ cat /sdcard/ui.xml | grep -q "run on this device" && said=1 && break
  done
  shot 2-unsupported
  i=10
  [ -n "${said:-}" ] && echo "ok: says that it can't run here" || { bad "Blender doesn't say that it can't run here"; busy; }
  tap OK; sleep 5; showing && bad "Blender stays open after that"
  sh_ "test -e $files/starting" && bad "offers safe mode next time"
  exit $fail
fi
for i in $(seq 120); do
  sleep 10; others
  sh_ dumpsys window | grep -q "Application Not Responding: $id" && { echo "didn't react for five seconds (at $((i * 10)) s)"; tap Wait; }
  [ "$i" = 3 ] && shot 2-started
  [ "$i" = 12 ] && busy
  [ "$i" = 40 ] && busy 40
  # (the window isn't up after seven minutes: it won't come)
  [ "$i" = 42 ] && sh_ "test -e $files/starting" && break
  sh_ "test -e $files/check.json" && [ -n "$(sh_ "cat $files/view.json 2>/dev/null")" ] && break
  # (its process can outlive its screen, so look at the screen; twice, in case adb was only slow)
  showing || { sleep 5; showing || { bad "Blender closed"; shot closed; exit 1; }; }
done
shot 3-viewer
steps() { sh_ cat "$files/$1" | python3 -c '
import json, sys
steps = json.load(sys.stdin)
for name, r in steps.items():
    print(name, "ok" if r["ok"] else "FAILED", r.get("value", r.get("error")), r.get("seconds", ""))
sys.exit(not all(r["ok"] for r in steps.values()))' || bad "not everything works in Blender ($1)"; }
steps check.json
sh_ "test -e $files/starting" && bad "Blender doesn't say that it started"
size=$(sh_ wm size | grep -oE '[0-9]+x[0-9]+' | tail -1); w=${size%x*} h=${size#*x}
# (Blender's window ends where the bar with Android's own buttons starts)
end=$(sh_ dumpsys window | grep -oE "type=navigationBars.*[fF]rame=\[[0-9]+,[0-9]+\]" | head -1 | grep -oE "[0-9]+\]$" | tr -d ']'); echo "the screen: $w x $h, Blender down to ${end:=$h}"
of() { sh_ cat "$files/view.json" | python3 -c 'import json, sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
sees() { # NAME SECONDS WHAT: the red cube is in the middle of the screen
  for _ in $(seq $(($2 / 5))); do
    shot "$1"
    ffmpeg -loglevel error -y -i "screens/$1.png" -vf "crop=iw*0.85:ih*0.5:0:ih*0.25,scale=100:100" -f rawvideo -pix_fmt rgb24 seen.rgb </dev/null
    if python3 -c '
d = open("seen.rgb", "rb").read()
red = sum(r > 80 and r > 2 * g and r > 2 * b for r, g, b in zip(d[::3], d[1::3], d[2::3])); print(red, "of 10000 points are red")
raise SystemExit(red < 200)'; then echo "ok: the model is there $3"; return; fi
    sleep 5
  done
  bad "no model on the screen $3"; i=0 busy 60
}
sees 4-first 60 "once its file is open"
before=$(sh_ cat "$files/view.json"); echo "$before"
sh_ input swipe $((w * 35 / 100)) $((h / 2)) $((w * 55 / 100)) $((h * 60 / 100)) 1500
sleep 6
after=$(sh_ cat "$files/view.json"); echo "$after"
python3 -c '
import json, sys
a, b = (json.loads(x)["turn"] for x in sys.argv[1:])
sys.exit(max(abs(x - y) for x, y in zip(a, b)) < 0.01)' "$before" "$after" && echo "ok: one finger turns the view" || bad "one finger doesn't turn the view"
sees 5-turned 30 "after turning it"
# Another app opens a file with it
sh_ am start -a android.intent.action.VIEW -t model/gltf-binary -d file:///sdcard/Download/blender-check/test.glb -n "$id/org.blender.blender.StartActivity"
for _ in $(seq 12); do sleep 5; [ "$(of shown)" = test.glb ] && break; done
[ "$(of shown)" = test.glb ] && echo "ok: opens what another app gives it" || bad "a file from another app isn't shown ($(of shown), $(of trouble))"
sees 6-glb 60 "when another app opens it"
# The Open button (the first one in the bar) brings Android's file picker, and back again
at=$(sh_ cat "$files/view.json" | python3 -c '
import json, sys
v = json.load(sys.stdin); w, h = map(int, sys.argv[1:]); x, y, _, tall = v["bar"]
print(int(x + 1.5 * tall), int(h - y - tall / 2))' "$w" "$end")
sh_ input tap $at; sleep 8; shot 7-picker
sh_ dumpsys activity activities | grep -qi "ResumedActivity.*documentsui" && echo "ok: Open shows the file picker" || bad "Open (at $at) doesn't show the file picker"
for _ in 1 2 3 4; do sh_ input keyevent BACK; sleep 3; showing && break; done # (it goes up through the folders first)
sees 8-back 60 "after closing the file picker"
# Once more, and this time a file is chosen (the picker starts in the downloads)
sh_ input tap $at; sleep 8; tap blender-check; sleep 4; shot 9-folder; tap test.blend
for _ in $(seq 12); do sleep 5; [ "$(of shown)" = test.blend ] && break; done
[ "$(of shown)" = test.blend ] && echo "ok: shows the chosen file" || bad "the chosen file isn't shown ($(of shown), $(of trouble))"
sees 10-chosen 60 "once it was chosen"
sh_ input keyevent HOME; sleep 5; sh_ am start -n "$id/org.blender.blender.StartActivity"; sleep 5
sees 11-again 60 "after going home and back"
sh_ touch "$files/lights"; sleep 5; shot 12-waiting
for _ in $(seq 40); do [ "$(of look) $(of waiting)" = "LIGHTS False" ] && break; sleep 5; done
sees 13-lights 120 "with its lights"
exit $fail
