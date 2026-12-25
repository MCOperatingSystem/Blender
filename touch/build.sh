#!/usr/bin/env bash
# Builds blender-touch.so.   touch/build.sh OUT [COMPILER]   (needs gcc, wayland-scanner,
# libwayland-dev, wayland-protocols, libx11-dev and libxi-dev)
set -euo pipefail
out=$1 cc=${2:-gcc}
here=$(cd "$(dirname "$0")" && pwd)
gen=$(mktemp -d)
trap 'rm -rf "$gen"' EXIT
protocols=$(pkg-config --variable=pkgdatadir wayland-protocols)
wayland-scanner client-header "$protocols/unstable/pointer-gestures/pointer-gestures-unstable-v1.xml" "$gen/pointer-gestures.h"
# (only the plain C headers of wayland are used, nothing of it is linked in)
cp "$(pkg-config --variable=includedir wayland-client)"/wayland-{client,client-core,client-protocol,util,version}.h "$gen/"
"$cc" -std=gnu11 -O2 -fno-strict-aliasing -foptimize-sibling-calls -Wall -Wextra -Werror -fPIC -shared \
    -fvisibility=hidden -I"$gen" -o "$out" "$here/blender-touch.c" -ldl -lm -lX11 -lXi -Wl,-z,defs -s
