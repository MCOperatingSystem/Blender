#!/usr/bin/env bash
# Moves simulated fingers over a real Blender, on Wayland and on X11 (XWayland).
#   touch/test/run.sh [BLENDER]
# Needs kwin-wayland, xwayland, dbus, gcc, libwayland-dev, libwayland-bin and plasma-wayland-protocols.
set -euo pipefail
blender=$(realpath -s "$(command -v "${1:-blender}")")
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
protocol=/usr/share/plasma-wayland-protocols/fake-input.xml
wayland-scanner client-header "$protocol" "$work/fake-input.h"
wayland-scanner private-code "$protocol" "$work/fake-input.c"
gcc -I"$work" "$here/fingers.c" "$work/fake-input.c" -o "$work/fingers" -lwayland-client
cp "$(command -v kwin_wayland)" "$work/kwin_wayland"  # (a copy has no special rights, which containers refuse)
[[ -d /tmp/.X11-unix ]] || mkdir -m 1777 /tmp/.X11-unix

session() {
    local mode=$1 home=$work/$1 xwayland=()
    mkdir -p -m 700 "$home/run"
    [[ $mode == x11 ]] && xwayland=(--xwayland)
    printf '#!/bin/sh\nexec python3 "%s" %s "%s" "%s" > "%s" 2>&1\n' "$here/gestures.py" "$mode" "$work/fingers" "$blender" \
        "$home/results" > "$home/start"
    chmod +x "$home/start"
    env HOME="$home" XDG_RUNTIME_DIR="$home/run" WAYLAND_DISPLAY="touch-$mode" LIBGL_ALWAYS_SOFTWARE=1 \
        KWIN_WAYLAND_NO_PERMISSION_CHECKS=1 XWAYLAND_NO_GLAMOR=1 QT_LOGGING_RULES='*=false' \
        timeout 300 dbus-run-session "$work/kwin_wayland" --virtual --width 1280 --height 800 "${xwayland[@]}" \
        --socket "touch-$mode" --exit-with-session "$home/start" \
        > "$home/log" 2>&1 || true
    echo "== $mode"
    cat "$home/results" || true
    [[ $(cat "$home/result" 2>/dev/null) == ok ]] || { tail -n 15 "$home/log" "$home/blender.log" || true; return 1; }
}
session wayland > "$work/first" & first=$!
fail=0
session x11 > "$work/second" || fail=1
wait $first || fail=1
cat "$work/first" "$work/second"
exit $fail
