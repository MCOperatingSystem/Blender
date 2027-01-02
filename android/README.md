# Blender Viewer for Android

Looks at Blender files and other 3D models (glTF, FBX, OBJ, STL, PLY, Alembic, USD) on phones and
tablets: Android 12 or newer, 64-bit ARM, Vulkan 1.1. It's the real Blender inside, so files look the
way they do on a computer, but without its editing tools: nobody models on a phone.

It is built here from source: the community port [simfeo/blender](https://github.com/simfeo/blender)
(which follows Blender's own `android` branch) at the commit in `base.txt`, plus `mcos.patch`:

- `scripts/startup/bl_mcos_viewer.py`, the viewer: one 3D view and a bar with Open, play, how it's drawn and
  the camera. `MCOS_VIEWER=1 blender` shows it on a computer
- the view stays between Android's own bars, so its bar at the bottom can be reached
- `OpenActivity.java`: the Open button is Android's own file picker
- its own app id, `org.mcos.blender`, so MCOS Updater can keep it up to date next to any other Blender
- the first start unpacks Blender's files with a progress bar instead of a frozen screen
- Android's "all files" switch is explained before the settings open
- a phone without Vulkan is told so; after a start that failed there is a safe mode and the error can be sent
- other apps can't run Python in it (the port takes command line arguments from any app, for development)

`version.txt` is the app's version: Blender 5.3.0 is 5.3.100, 5.3.1 is 5.3.200, and the last two
digits count our own changes. Raise it to release.

- `build.sh`: fetches everything and builds `out/blender-android-VERSION.apk` (CI: about an hour the first time)
- `test/try.sh`: installs it on an emulated phone, goes through the first start, and has the viewer
  show files of several kinds (`test/check.py`), turn them by finger and open one from another app

To change the patch: check out the base commit, `git apply` it, edit, `git add -A`,
`git diff --cached --binary > mcos.patch`.
