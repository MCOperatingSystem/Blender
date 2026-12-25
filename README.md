# Blender for MC OS

[Blender](https://www.blender.org) as real system packages: the official Linux build from
download.blender.org, **unchanged**, packaged as `.deb` (Debian, Ubuntu), `.rpm` (Fedora, MC OS) and
`.pkg.tar.zst` (Arch). No code changes are made to Blender; touchscreen support sits next to it.

- Every day, `.github/workflows/release.yml` checks for a new Blender version. When there is one, it
  downloads the build (checked against Blender's own sha256 list), packages it with
  [nfpm](https://nfpm.goreleaser.com), installs each package on Debian, Fedora and Arch, starts
  Blender there, moves simulated fingers over it, and publishes
  release `v<version>-<revision>`. Raise the number in `REVISION` to release the same Blender again.
- The package is `blender-official`. It installs to `/opt/blender`, with a small starter at `/usr/bin/blender`,
  Blender's own menu entry and icons. It provides `blender` and takes the place of the system's own
  `blender` package.
- The MCOS Store lists it under Artist.

## Touchscreen

To Blender a finger is the left mouse button, so dragging one draws a selection box. `touch/` is a small
library that `/usr/bin/blender` loads with Blender (Wayland and X11), which changes that:

| Fingers | Blender |
| --- | --- |
| tap | click |
| drag | turn the 3D view, scroll panels, move around in other editors |
| two fingers | move the 3D view, pinch to zoom |
| hold, then drag | sliders, gizmos, box select, brushes |
| hold, then let go | right click |

`BLENDER_TOUCH=0 blender` starts Blender without it. `touch/test/run.sh` tests it with a real Blender.

Blender is free software under the GNU GPL (see LICENSE); its source code is at
https://projects.blender.org/blender/blender. "Blender" is a trademark of the Blender Foundation;
this project isn't made or endorsed by them.

Build locally: `scripts/build.sh VERSION x64 out` (needs nfpm, curl and what `touch/build.sh` lists).
