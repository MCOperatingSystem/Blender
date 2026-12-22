# Blender for MC OS

[Blender](https://www.blender.org) as real system packages: the official Linux build from
download.blender.org, **unchanged**, packaged as `.deb` (Debian, Ubuntu), `.rpm` (Fedora, MC OS) and
`.pkg.tar.zst` (Arch). No code changes are made to Blender.

- Every day, `.github/workflows/release.yml` checks for a new Blender version. When there is one, it
  downloads the build (checked against Blender's own sha256 list), packages it with
  [nfpm](https://nfpm.goreleaser.com), installs each package on Debian, Fedora and Arch, starts
  Blender there, and publishes release `v<version>`.
- The package is `blender-official`. It installs to `/opt/blender`, with `/usr/bin/blender`, Blender's
  own menu entry and icons. It provides `blender` and takes the place of the system's own
  `blender` package.
- The MCOS Store lists it under Artist.

Blender is free software under the GNU GPL (see LICENSE); its source code is at
https://projects.blender.org/blender/blender. "Blender" is a trademark of the Blender Foundation;
this project isn't made or endorsed by them.

Build locally: `scripts/build.sh VERSION x64 out` (needs nfpm and curl).
