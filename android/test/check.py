"""Runs inside Blender on the phone (blender_args.txt: --python). Makes a few 3D files, lets the viewer
show each of them and writes what came out to FILES/check.json; keeps what the viewer shows in
FILES/view.json, so the test can see whether a finger turned it or another file came."""
import json
import os
import time
import traceback

import bpy

import bl_mcos_viewer as viewer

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
    """A red cube that turns, a smooth ball, a lamp and a camera."""
    import bmesh
    scene = bpy.context.scene
    for name, place in (("Cube", (0, 0, 0)), ("Ball", (3, 0, 0))):
        mesh = bpy.data.meshes.new(name)
        shape = bmesh.new()
        if name == "Cube":
            bmesh.ops.create_cube(shape, size=2)
        else:
            bmesh.ops.create_uvsphere(shape, u_segments=32, v_segments=16, radius=1.2)
        shape.to_mesh(mesh)
        shape.free()
        made = bpy.data.objects.new(name, mesh)
        made.location = place
        scene.collection.objects.link(made)
    cube = bpy.data.objects["Cube"]
    red = bpy.data.materials.new("Red")
    red.use_nodes = True
    red.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (1, 0.1, 0.1, 1)
    cube.data.materials.append(red)
    cube.keyframe_insert("rotation_euler", frame=1)
    cube.rotation_euler = (0, 0, 3)
    cube.keyframe_insert("rotation_euler", frame=60)
    lamp = bpy.data.objects.new("Lamp", bpy.data.lights.new("Lamp", 'POINT'))
    lamp.data.energy, lamp.location = 1000, (4, -4, 6)
    camera = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    camera.location, camera.rotation_euler = (1.5, -12, 2), (1.45, 0, 0)
    for o in (lamp, camera):
        scene.collection.objects.link(o)
    scene.camera = camera
    return len(scene.objects)


def write_files():
    with viewer.in_view():
        bpy.ops.wm.save_as_mainfile(filepath=OUT + "/test.blend", copy=True)
        bpy.ops.export_scene.gltf(filepath=OUT + "/test.glb")
        bpy.ops.wm.stl_export(filepath=OUT + "/test.stl")
        bpy.ops.wm.obj_export(filepath=OUT + "/test.obj")
        bpy.ops.wm.usd_export(filepath=OUT + "/test.usdc")
    return {f: os.path.getsize(f"{OUT}/{f}") for f in sorted(os.listdir(OUT))}


def show(name, least):
    viewer.show(f"{OUT}/{name}")
    assert not viewer.trouble, viewer.trouble
    meshes = [o.name for o in bpy.context.scene.objects if o.type == 'MESH']
    assert viewer.shown == name and len(meshes) >= least, (viewer.shown, meshes)
    areas = [a.type for w in bpy.context.window_manager.windows for a in w.screen.areas]
    assert areas == ['VIEW_3D'], areas
    return [meshes, viewer.looks()]


def not_a_model():
    with open(OUT + "/broken.fbx", "w") as f:
        f.write("no")
    viewer.show(OUT + "/broken.fbx")
    assert viewer.trouble and not viewer.shown, (viewer.trouble, viewer.shown)
    return viewer.trouble


def no_tools():
    """Whatever could still change something: only looking around is left."""
    left = {i.idname for k in bpy.context.window_manager.keyconfigs.user.keymaps
            if k.name not in viewer.WHOLE_KEYMAPS and not k.is_modal for i in k.keymap_items if i.active}
    assert left <= viewer.ALLOWED, left - viewer.ALLOWED
    return len(left)


def main():
    os.makedirs(OUT, exist_ok=True)
    step("gpu", gpu_info)
    step("model", model)
    step("files", write_files)
    step("stl", lambda: show("test.stl", 1))
    step("obj", lambda: show("test.obj", 2))
    step("usd", lambda: show("test.usdc", 2))
    step("broken", not_a_model)
    step("blend", lambda: show("test.blend", 2))
    step("moves", lambda: viewer.moves() or 1 / 0)
    step("tools", no_tools)
    write("check.json", results)
    bpy.app.timers.register(watch, persistent=True)


def write(name, what):
    with open(FILES + "/check.tmp", "w") as f:
        json.dump(what, f)
    os.replace(FILES + "/check.tmp", FILES + "/" + name)


def watch():
    if os.path.exists(FILES + "/lights"):  # (the test asks for the Lights look)
        os.remove(FILES + "/lights")
        viewer.look('LIGHTS')
    found = viewer.view()
    if found:
        window, area, _region, space = found
        write("view.json", {"shown": viewer.shown, "trouble": viewer.trouble, "look": viewer.looks(), "waiting": bool(viewer.waiting), "turn": list(space.region_3d.view_rotation),
                            "distance": space.region_3d.view_distance, "objects": len(bpy.context.scene.objects),
                            "playing": window.screen.is_animation_playing,
                            "window": [window.width, window.height],
                            "bar": next([r.x, r.y, r.width, r.height] for r in area.regions if r.type == 'HEADER'),
                            "scale": bpy.context.preferences.system.ui_scale})
    return 1.0


bpy.app.timers.register(main, first_interval=6, persistent=True)
