#!/usr/bin/env bash
# Prints the newest stable Blender version on download.blender.org, like "5.0.1".
set -euo pipefail
base=https://download.blender.org/release
fetch() { curl -fsSL --retry 5 --retry-all-errors "$1"; }
# folders like Blender5.0/ (only stable releases are there; alphas and betas are on builder.blender.org)
series=$(fetch "$base/" | grep -oE 'href="Blender[0-9]+\.[0-9]+/"' | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -n 1)
[[ -n $series ]] || { echo "no Blender series found" >&2; exit 1; }
version=$(fetch "$base/Blender$series/" | grep -oE "blender-$series(\.[0-9]+)?-linux-x64\.tar\.xz\"" |
          sed -E 's/^blender-(.*)-linux-x64\.tar\.xz"$/\1/' | sort -V | tail -n 1)
[[ -n $version ]] || { echo "no Linux build in Blender$series" >&2; exit 1; }
echo "$version"
