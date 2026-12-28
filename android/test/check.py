"""Runs inside Blender on the phone (blender_args.txt: --python). Does a bit of everything and
writes what came out to FILES/check.json (and usd.json, once usd.go is there); keeps the 3D view's rotation in FILES/view.json, so the
test can see whether a finger turned it."""
import json
import os
import sys
import time
import traceback

import bpy

FILES = os.path.dirname(os.path.abspath(__file__))
OUT = "/sdcard/Download/blender-check"
results = {}


def step(name, what):
    t = time.time()
    try:
        value = what()
        results[name] = {"ok": True, "value": value, "seconds": round(time.time() - t, 1)}
    except Exception:
        results[name] = {"ok": False, "error": traceback.format_exc()}
    print("CHECK", name, json.dumps(results[name]), flush=True)


def gpu_info():
    import gpu
    return [gpu.platform.backend_type_get(), gpu.platform.renderer_get(), gpu.platform.version_get()]


def model():
    cube = bpy.data.objects["Cube"]
    bpy.ops.mesh.primitive_uv_sphere_add(radius=1.3)
    ball = bpy.context.object
    cut = cube.modifiers.new("cut", "BOOLEAN")
    cut.object, cut.operation, cut.solver = ball, "DIFFERENCE", "EXACT"
    cube.modifiers.new("smooth", "SUBSURF").levels = 2
    ball.hide_set(True)
    ball.hide_render = True
    mesh = cube.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
    assert len(mesh.polygons) > 500, len(mesh.polygons)
    return len(mesh.polygons)


def render(engine):
    scene = bpy.context.scene
    scene.render.engine = engine
    scene.render.resolution_x, scene.render.resolution_y = 160, 90
    scene.render.resolution_percentage = 100
    if engine == "CYCLES":
        scene.cycles.samples = 4
        scene.cycles.use_denoising = True
    path = f"{OUT}/{engine}.png"
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    image = bpy.data.images.load(path)
    grey = list(image.pixels)[::4]
    spread = max(grey) - min(grey)
    assert spread > 0.1, f"the picture is one colour ({min(grey)}..{max(grey)})"
    return round(spread, 2)


def save():
    path = f"{OUT}/test.blend"
    bpy.ops.wm.save_as_mainfile(filepath=path, copy=True)
    with bpy.data.libraries.load(path) as (inside, _):
        assert "Cube" in inside.objects
    return os.path.getsize(path)


def export(what, path):
    what(filepath=path)
    return os.path.getsize(path)


def main():
    os.makedirs(OUT, exist_ok=True)
    step("gpu", gpu_info)
    step("model", model)
    step("save", save)
    step("glb", lambda: export(bpy.ops.export_scene.gltf, OUT + "/test.glb"))
    step("stl", lambda: export(bpy.ops.wm.stl_export, OUT + "/test.stl"))
    step("cycles", lambda: render("CYCLES"))
    step("eevee", lambda: render("BLENDER_EEVEE"))
    write("check.json")
    bpy.app.timers.register(watch)


def write(name):
    with open(FILES + "/check.tmp", "w") as f:
        json.dump(results, f)
    os.replace(FILES + "/check.tmp", FILES + "/" + name)


def watch():
    if os.path.exists(FILES + "/usd.go"):  # (last, because it has closed Blender)
        os.remove(FILES + "/usd.go")
        results.clear()
        step("usd", lambda: export(bpy.ops.wm.usd_export, OUT + "/test.usdc"))
        write("usd.json")
    for area in bpy.context.window_manager.windows[0].screen.areas:
        if area.type == "VIEW_3D":
            view = area.spaces.active.region_3d
            with open(FILES + "/view.tmp", "w") as f:
                json.dump({"turn": list(view.view_rotation), "distance": view.view_distance, "mode": bpy.context.mode,
                           "area": [area.x, area.y, area.width, area.height],
                           "scale": bpy.context.preferences.system.ui_scale}, f)
            os.replace(FILES + "/view.tmp", FILES + "/view.json")
    return 1.0


bpy.app.timers.register(main, first_interval=6)
