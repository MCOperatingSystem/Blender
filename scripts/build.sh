#!/usr/bin/env bash
# Turns Blender's official Linux build into .deb, .rpm and Arch packages, unchanged, with touchscreen
# support next to it (see touch/).
#   scripts/build.sh VERSION ARCH OUT   (ARCH: x64 or arm64, on such a computer; needs nfpm and what
#                                        touch/build.sh needs)
# The build is downloaded from download.blender.org and checked against Blender's own sha256 list.
set -euo pipefail
version=$1 arch=$2 out=$3
here=$(cd "$(dirname "$0")/.." && pwd)
release=${PKGREL:-$(cat "$here/REVISION")}
series=$(cut -d. -f1-2 <<<"$version")
base=https://download.blender.org/release/Blender$series
name=blender-$version-linux-$arch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

if [[ -n ${BLENDER_TARBALL:-} ]]; then  # (tests: a tarball made by hand)
    cp "$BLENDER_TARBALL" "$work/$name.tar.xz"
else
    curl -fsSL --retry 5 --retry-all-errors -o "$work/$name.tar.xz" "$base/$name.tar.xz"
    curl -fsSL --retry 5 --retry-all-errors -o "$work/sums" "$base/blender-$version.sha256"
    grep " $name.tar.xz\$" "$work/sums" | sed "s| $name.tar.xz\$| $work/$name.tar.xz|" > "$work/check"
    [[ -s $work/check ]] || { echo "no checksum for $name.tar.xz" >&2; exit 1; }
    sha256sum -c "$work/check"
fi
tar -xJf "$work/$name.tar.xz" -C "$work"
root=$work/$name
[[ -x $root/blender ]] || { echo "the build has no blender program" >&2; exit 1; }

case $arch in
    x64) nfpm_arch=amd64 ;;
    arm64) nfpm_arch=arm64 ;;
    *) echo "unknown arch $arch" >&2; exit 2 ;;
esac

"$here/touch/build.sh" "$work/blender-touch.so"

# Blender's own menu entry and icons, as they come in the build
extra=""
[[ -f $root/blender.desktop ]] && extra+="
  - src: $root/blender.desktop
    dst: /usr/share/applications/blender.desktop"
[[ -f $root/blender.svg ]] && extra+="
  - src: $root/blender.svg
    dst: /usr/share/icons/hicolor/scalable/apps/blender.svg"
[[ -f $root/blender-symbolic.svg ]] && extra+="
  - src: $root/blender-symbolic.svg
    dst: /usr/share/icons/hicolor/symbolic/apps/blender-symbolic.svg"
[[ -x $root/blender-thumbnailer ]] && extra+="
  - src: /opt/blender/blender-thumbnailer
    dst: /usr/bin/blender-thumbnailer
    type: symlink"

cat > "$work/nfpm.yaml" <<YAML
name: blender-official
arch: $nfpm_arch
platform: linux
version: $version
release: $release
section: graphics
priority: optional
maintainer: MC OS <noreply@github.com>
description: |
  Blender, the free 3D creation suite: modelling, sculpting, animation, rendering.
  The official build from blender.org, unchanged, packaged for this system, with touchscreen support.
vendor: Blender Foundation (packaged by MC OS)
homepage: https://www.blender.org
license: GPL-3.0-or-later
provides:
  - blender
conflicts:
  - blender
replaces:
  - blender
overrides:
  deb:
    depends: [libc6, libx11-6, libxi6, libxxf86vm1, libxfixes3, libxrender1, libxkbcommon0, libsm6, libgl1]
  rpm:
    depends: [glibc, libX11, libXi, libXxf86vm, libXfixes, libXrender, libxkbcommon, libSM, libglvnd-glx]
  archlinux:
    depends: [glibc, libx11, libxi, libxxf86vm, libxfixes, libxrender, libxkbcommon, libsm, libglvnd]
deb:
  compression: zstd
rpm:
  compression: zstd
contents:
  - src: $root
    dst: /opt/blender
    type: tree
  - src: $here/touch/blender.sh
    dst: /usr/bin/blender
    file_info:
      mode: 0755
  - src: $work/blender-touch.so
    dst: /usr/lib/blender-touch/blender-touch.so
    file_info:
      mode: 0755$extra
YAML

for packager in deb rpm archlinux; do
    nfpm package --config "$work/nfpm.yaml" --packager "$packager" --target "$out/"
done
ls -l "$out"
