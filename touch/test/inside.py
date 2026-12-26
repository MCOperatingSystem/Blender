"""Runs in Blender: writes what the window looks like to $STATE, again and again."""
import json
import os

import bpy
from bpy_extras.view3d_utils import location_3d_to_region_2d

bpy.context.preferences.view.show_splash = False


reports = 0


def report():
    global reports
    reports += 1
    window = bpy.context.window_manager.windows[0]
    view = next(a for a in window.screen.areas if a.type == "VIEW_3D")
    panels = next(a for a in window.screen.areas if a.type == "PROPERTIES")
    region = next(r for r in view.regions if r.type == "WINDOW")
    panel = next(r for r in panels.regions if r.type == "WINDOW")
    r3d = view.spaces[0].region_3d
    origin = location_3d_to_region_2d(region, r3d, (0, 0, 0))
    x_axis = location_3d_to_region_2d(region, r3d, (1, 0, 0))
    state = {
        "reports": reports,
        "height": window.height,
        "origin": list(origin) if origin else None,
        "x_axis": list(x_axis) if x_axis else None,
        "rotation": list(r3d.view_rotation),
        "distance": r3d.view_distance,
        "selected": sorted(o.name for o in window.view_layer.objects if o.select_get()),
        "cube_x": bpy.data.objects["Cube"].location.x,
        "scrolled": panel.view2d.region_to_view(0, 0)[1],
    }
    path = os.environ["STATE"]
    with open(path + ".new", "w") as f:
        json.dump(state, f)
    os.replace(path + ".new", path)
    return 0.1


bpy.app.timers.register(report, first_interval=1)
