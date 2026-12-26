#!/usr/bin/env bash
# Builds Blender for Android into out/blender-android-VERSION.apk.   build.sh WORK_FOLDER KEYSTORE
# Needs gcc-14, cmake, ninja, git-lfs, patchelf, zip, JDK 17 (JAVA_HOME) and Android's sdkmanager.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd)
key=$(realpath "$2")
{ read -r url; read -r commit; } < "$here/base.txt"
version=$(cat "$here/version.txt")
[[ $version =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || { echo "bad version $version"; exit 1; }
code=$(IFS=. read -r a b c <<<"$version"; echo $((a * 1000000 + b * 1000 + c)))

fetch() { # url commit folder
  git init -q "$3"
  # (public files, but Blender's server asks for a name anyway)
  git -C "$3" config credential.https://projects.blender.org.helper '!f() { echo username=; echo password=; }; f'
  git -C "$3" lfs install --local >/dev/null
  git -C "$3" remote add origin "$1" 2>/dev/null || true
  for try in 1 2 3 4; do
    git -C "$3" fetch -q --depth 1 origin "$2" && git -C "$3" checkout -qf FETCH_HEAD && return
    sleep $((try * 20))
  done
  return 1
}
echo "::group::Source"
fetch "$url" "$commit" "$work/blender"
cd "$work/blender"
for lib in android_arm64 linux_x64; do
  fetch "https://projects.blender.org/blender/lib-$lib.git" "$(git ls-tree HEAD "lib/$lib" | awk '{print $3}')" "lib/$lib"
done
! head -c 40 release/datafiles/startup.blend | grep -q git-lfs || { echo "large files are missing"; exit 1; }
git apply "$here/mcos.patch"
echo "::endgroup::"

echo "::group::Android SDK"
sdk=$HOME/android-sdk ndk=$HOME/android-sdk/ndk/30.0.14904198-beta1
if [ ! -d "$ndk" ]; then
  # (r30: the prebuilt libraries need its libc++)
  curl -fsSL --retry 4 -o "$work/ndk.zip" https://dl.google.com/android/repository/android-ndk-r30-linux.zip
  mkdir -p "$sdk/ndk"
  unzip -q "$work/ndk.zip" -d "$work/ndk"
  mv "$work"/ndk/android-ndk-r30* "$ndk"
  rm "$work/ndk.zip"
fi
manager=$(ls "$ANDROID_HOME"/cmdline-tools/*/bin/sdkmanager | tail -1)
(yes || true) | "$manager" --sdk_root="$sdk" "platforms;android-35" "build-tools;35.0.1" "platform-tools" >/dev/null
headers=$work/blender_build_android/lib/vulkan_headers
if [ ! -d "$headers" ]; then
  vulkan=$(sed -nE 's/^set\(VULKAN_VERSION ([0-9.]+)\)/\1/p' build_files/build_environment/cmake/versions.cmake)
  mkdir -p "$headers"
  curl -fsSL --retry 4 "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v$vulkan.tar.gz" |
    tar xz -C "$headers" --strip-components=1
fi
echo "::endgroup::"

unset ANDROID_HOME ANDROID_NDK_ROOT ANDROID_NDK_HOME ANDROID_NDK
export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache
export BLENDER_ANDROID_VERSION_NAME=$version BLENDER_ANDROID_VERSION_CODE=$code
export BLENDER_ANDROID_KEYSTORE=$key BLENDER_ANDROID_KEY_ALIAS=${ANDROID_KEY_ALIAS:-server-link}
export BLENDER_ANDROID_KEYSTORE_PASS=KEY_PASSWORD KEY_PASSWORD=${ANDROID_KEYSTORE_PASSWORD:-server-link-public}
echo "::group::Denoiser"
eval "export $(build_files/android/build_oidn.sh | grep ^BLENDER_ANDROID_OIDN_ROOT=)"
echo "::endgroup::"
build_files/android/build_apk.sh full

mkdir -p "$here/../out"
apk=$here/../out/blender-android-$version.apk
cp "$work/blender_build_android/android_apk_stage_full/blender-full.apk" "$apk"
"$sdk/build-tools/35.0.1/apksigner" verify --print-certs "$apk"
"$sdk/build-tools/35.0.1/aapt2" dump badging "$apk" | head -3
ls -l "$apk"
