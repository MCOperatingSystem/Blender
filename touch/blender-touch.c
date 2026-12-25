/* Touchscreen support for Blender on Linux.
 *
 * To Blender a finger is the left mouse button, so dragging one draws a selection box and the view
 * can't be moved. This small library is loaded next to the unchanged Blender (see blender.sh) and
 * gives fingers their usual meaning:
 *
 *   tap                     click
 *   drag                    middle button drag: turns the 3D view, scrolls panels, moves other editors
 *   two fingers             move the 3D view; pinch to zoom
 *   hold, then drag         left button drag: sliders, gizmos, box select, brushes
 *   hold, then let go       right click
 *
 * gestures.h knows what fingers mean, wayland.h and x11.h tell Blender.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>

#define EXPORT __attribute__((visibility("default")))

#include "gestures.h"
#include "wayland.h"
#include "x11.h"

static void *(*real_dlsym)(void *, const char *);

static void find_dlsym(void)
{
#if defined(__x86_64__)
  real_dlsym = dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.2.5");
#elif defined(__aarch64__)
  real_dlsym = dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.17");
#else
#  error "add this system's first glibc version"
#endif
}

__attribute__((constructor)) static void start(void)
{
  /* Programs that Blender starts don't need this. blender.sh kept the old value. */
  const char *old = getenv("BLENDER_TOUCH_OLD_PRELOAD");
  if (old && *old) {
    setenv("LD_PRELOAD", old, 1);
  }
  else {
    unsetenv("LD_PRELOAD");
  }
  unsetenv("BLENDER_TOUCH_OLD_PRELOAD");
  if (!real_dlsym) {
    find_dlsym();
  }
  real_next_event = real_dlsym(RTLD_NEXT, "XNextEvent");
  real_create_window = real_dlsym(RTLD_NEXT, "XCreateWindow");
  real_warp = real_dlsym(RTLD_NEXT, "XWarpPointer");
}

EXPORT void *dlsym(void *restrict handle, const char *restrict name)
{
  if (!real_dlsym) {
    find_dlsym();
  }
  if (handle != RTLD_NEXT && handle != RTLD_DEFAULT && !strcmp(name, "wl_proxy_add_listener")) {
    return wayland_hook(real_dlsym(handle, name), real_dlsym(handle, "wl_proxy_get_class"),
                        real_dlsym(handle, "wl_proxy_get_version"));
  }
  /* A jump, not a call (built with -O2): RTLD_NEXT depends on who is asking. */
  return real_dlsym(handle, name);
}
