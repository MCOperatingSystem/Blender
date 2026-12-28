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
(yes || true) | "$manager" --sdk_root="$sdk" "platforms;android-36" "build-tools;36.0.0" "platform-tools" >/dev/null
echo "::endgroup::"

unset ANDROID_HOME ANDROID_NDK_ROOT ANDROID_NDK_HOME ANDROID_NDK
export CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache
export MCOS_VERSION=$version MCOS_VERSION_CODE=$code MCOS_KEYSTORE=$key
export MCOS_KEY_ALIAS=${ANDROID_KEY_ALIAS:-server-link} MCOS_KEY_PASSWORD=${ANDROID_KEYSTORE_PASSWORD:-server-link-public}
echo "::group::Denoiser"
oidn=$(bash build_files/android/build_oidn.sh | sed -n 's/^BLENDER_ANDROID_OIDN_ROOT=//p')
[ -f "$oidn/lib/libOpenImageDenoise_core.a" ] || { echo "the denoiser wasn't built"; exit 1; }
echo "::endgroup::"

# The port has two ways to build in it. This is the current one (SDL and Gradle, release/android);
# build_files/android/build_apk.sh packages an older app that this source no longer works with.
set +u; source build_files/android/env.sh; set -u  # (host compilers and libraries)
build=$work/build
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$PWD/build_files/cmake/platform/platform_android_toolchain.cmake" \
  -DANDROID_NDK_ROOT="$ndk" -DANDROID_OIDN_ROOT="$oidn" \
  -DHOST_C_COMPILER="$ANDROID_HOST_CC" -DHOST_CXX_COMPILER="$ANDROID_HOST_CXX"
ninja -C "$build" gradle_assemble

mkdir -p "$here/../out"
apk=$here/../out/blender-android-$version.apk
cp "$build/gradle/app/build/outputs/apk/release/app-release.apk" "$apk"
# (the app has no names of functions in it; the phone test looks up a crash with these)
"$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm" -nC --defined-only "$(find "$build" -name libblender.so -not -path "$build/gradle/*" -print -quit)" |
  grep -i " [tw] " | gzip > "$here/../out/functions.txt.gz" || true
tools=$sdk/build-tools/36.0.0
"$tools/apksigner" verify --print-certs "$apk"
"$tools/aapt2" dump badging "$apk" | grep -E "^package|dkVersion|debuggable|launchable" || true
ls -l "$apk"
