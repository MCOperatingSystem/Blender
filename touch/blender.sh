#!/bin/sh
# Starts Blender with touchscreen support (https://github.com/MCOperatingSystem/Blender, touch/).
# BLENDER_TOUCH=0 blender   starts it without.
touch=/usr/lib/blender-touch/blender-touch.so
if [ "$BLENDER_TOUCH" != 0 ] && [ -r "$touch" ]; then
    export BLENDER_TOUCH_OLD_PRELOAD="$LD_PRELOAD"
    export LD_PRELOAD="$touch${LD_PRELOAD:+:$LD_PRELOAD}"
fi
exec /opt/blender/blender "$@"
