"""Runs in a KWin session: starts Blender, moves fingers over it and checks what Blender did.
gestures.py wayland|x11 FINGERS BLENDER"""
import json
import math
import os
import subprocess
import sys
import time

mode, fingers_program, blender = sys.argv[1:]
here = os.path.dirname(os.path.abspath(__file__))
state_file = os.path.join(os.environ["HOME"], "state.json")
env = dict(os.environ, STATE=state_file)
if mode == "x11":
    env.pop("WAYLAND_DISPLAY")
log = open(os.path.join(os.environ["HOME"], "blender.log"), "w")
app = subprocess.Popen([blender, "--gpu-backend", "opengl", "--factory-startup", "-p", "0", "0", "1200", "800",
                        "--python", os.path.join(here, "inside.py")], env=env, stdout=log, stderr=log)
hand = subprocess.Popen([fingers_program], stdin=subprocess.PIPE, text=True)
# The 1200 wide window is in the middle of the 1280 wide screen on Wayland, at the left on X11.
left = 40 if mode == "wayland" else 0
failed = []


def state():
    """What Blender last reported, and how many reports there were."""
    with open(state_file) as f:
        now = json.load(f)
    return now.pop("reports"), now


def do(*lines):
    """Sends the lines, waits until Blender is still, and returns its state."""
    hand.stdin.write("\n".join(lines) + "\n")
    hand.stdin.flush()
    time.sleep(sum(int(l.split()[1]) for l in lines if l.startswith("s ")) / 1000 + 0.5)
    # Still means that new reports say the same. An old report says the same too while Blender is
    # busy (it prepares its drawing at the first click), and then the fingers haven't reached it yet.
    count, before = state()
    for _ in range(100):
        time.sleep(0.4)
        new, now = state()
        if new >= count + 3:
            if now == before:
                break
            count, before = new, now
    return now


def drag(x, y, dx, dy, hold=40, steps=20):
    return [f"d 0 {left + x} {y}", f"s {hold}"] + [
        line for i in range(1, steps + 1)
        for line in (f"m 0 {left + x + dx * i / steps} {y + dy * i / steps}", "s 25")] + ["u 0"]


def two(a, b, steps=20):
    lines = [f"d 0 {left + a[0]} {a[1]}", "s 20", f"d 1 {left + b[0]} {b[1]}", "s 20"]
    for i in range(1, steps + 1):
        lines += [f"m {n} {left + f[0] + f[2] * i / steps} {f[1] + f[3] * i / steps}" for n, f in enumerate((a, b))]
        lines.append("s 25")
    return lines + ["u 1", "s 20", "u 0"]


def check(what, ok, *values):
    print("ok  " if ok else "FAIL", what, "" if ok else values, flush=True)
    if not ok:
        failed.append(what)


for _ in range(600):
    if os.path.exists(state_file):
        break
    if app.poll() is not None:
        sys.exit("Blender didn't start")
    time.sleep(0.1)
time.sleep(1)

try:
    # KWin's pretend touchscreen appears with its first touch, which Blender may miss.
    do(f"p {left + 600} 780", "s 300", f"d 0 {left + 560} 700", "s 30", "u 0", "s 500")
    s = do(f"d 0 {left + 560} 650", "s 30", "u 0")
    check("tapping an empty spot deselects", s["selected"] == [], s["selected"])

    old, s = s, do(*drag(400, 350, 200, 0))
    check("one finger turns the view, with the finger",
          s["x_axis"][0] - s["origin"][0] > old["x_axis"][0] - old["origin"][0] + 10 and
          s["rotation"] != old["rotation"], old, s)
    check("... and selects and moves nothing", s["selected"] == [] and s["distance"] == old["distance"], s)

    s = do(*drag(400, 350, -200, 0))
    turned = old["rotation"]
    check("turning back ends where it began", math.dist(s["rotation"], turned) < 0.05, s["rotation"], turned)

    old, s = s, do(*two((400, 350, 150, 60), (520, 350, 150, 60)))
    moved = [b - a for a, b in zip(old["origin"], s["origin"])]
    check("two fingers move the view as far as they went", math.dist(moved, (150, -60)) < 12, moved)
    check("... without turning it", s["rotation"] == old["rotation"])
    s = do(*two((550, 410, -150, -60), (670, 410, -150, -60)))

    old, s = s, do(*two((400, 350, -100, 0), (520, 350, 100, 0)))
    zoom = old["distance"] / s["distance"]
    check("spreading two fingers zooms in", 2 < zoom < 3.3, zoom)
    s = do(*two((300, 350, 100, 0), (620, 350, -100, 0)))
    check("pinching zooms out again", 0.7 < old["distance"] / s["distance"] < 1.4, s["distance"])

    s = do(*drag(210, 150, 500, 450, hold=500))
    check("holding, then dragging draws a selection box", s["selected"] == ["Camera", "Cube", "Light"], s["selected"])

    old, s = s, do(*drag(1100, 650, 0, -150))
    check("a finger scrolls panels", s["scrolled"] < old["scrolled"] - 10, old["scrolled"], s["scrolled"])
    s = do(*drag(1100, 500, 0, 150))
    check("... and back", abs(s["scrolled"] - old["scrolled"]) < 2, s["scrolled"])

    s = do(*drag(1112, 309, 60, 0, hold=500))
    check("holding, then dragging changes a number", s["cube_x"] > 0.1, s["cube_x"])

    s = do(f"p {left + 480} 300", "s 200", "b 1", "s 60", "b 0")
    check("the mouse still clicks", s["selected"] == [], s["selected"])
    check("Blender still runs", app.poll() is None)
finally:
    app.kill()
    hand.stdin.close()
print(f"{mode}: " + (f"{len(failed)} failed" if failed else "all fine"))
with open(os.path.join(os.environ["HOME"], "result"), "w") as f:
    f.write("failed" if failed else "ok")
