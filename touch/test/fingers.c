/* Pretends to be a touchscreen and a mouse, through KWin. One command per line on stdin:
 *   d ID X Y, m ID X Y, u ID   finger down, move, up      s MS   wait
 *   p X Y                      mouse to                   b 0|1  left mouse button */
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <wayland-client.h>
#include "fake-input.h"

static struct org_kde_kwin_fake_input *fake;

static void global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version)
{
  (void)data;
  if (!strcmp(interface, "org_kde_kwin_fake_input")) {
    fake = wl_registry_bind(registry, name, &org_kde_kwin_fake_input_interface, version < 4 ? version : 4);
  }
}
static void removed(void *data, struct wl_registry *registry, uint32_t name)
{
  (void)data, (void)registry, (void)name;
}
static const struct wl_registry_listener listener = {global, removed};

int main(void)
{
  struct wl_display *display = wl_display_connect(NULL);
  if (!display) {
    return 1;
  }
  wl_registry_add_listener(wl_display_get_registry(display), &listener, NULL);
  wl_display_roundtrip(display);
  if (!fake) {
    return fputs("KWin offers no fake input\n", stderr), 1;
  }
  org_kde_kwin_fake_input_authenticate(fake, "test", "test");
  char line[100], c;
  int id, moved = 0;
  double x, y;
  while (fgets(line, sizeof(line), stdin)) {
    c = line[0];
    if (moved && c != 'm') { /* fingers that moved together are one frame */
      org_kde_kwin_fake_input_touch_frame(fake);
      moved = 0;
    }
    if (c == 'd' && sscanf(line, "d %d %lf %lf", &id, &x, &y) == 3) {
      org_kde_kwin_fake_input_touch_down(fake, id, wl_fixed_from_double(x), wl_fixed_from_double(y));
      org_kde_kwin_fake_input_touch_frame(fake);
    }
    else if (c == 'm' && sscanf(line, "m %d %lf %lf", &id, &x, &y) == 3) {
      org_kde_kwin_fake_input_touch_motion(fake, id, wl_fixed_from_double(x), wl_fixed_from_double(y));
      moved = 1;
    }
    else if (c == 'u' && sscanf(line, "u %d", &id) == 1) {
      org_kde_kwin_fake_input_touch_up(fake, id);
      org_kde_kwin_fake_input_touch_frame(fake);
    }
    else if (c == 'p' && sscanf(line, "p %lf %lf", &x, &y) == 2) {
      org_kde_kwin_fake_input_pointer_motion_absolute(fake, wl_fixed_from_double(x), wl_fixed_from_double(y));
    }
    else if (c == 'b' && sscanf(line, "b %d", &id) == 1) {
      org_kde_kwin_fake_input_button(fake, 0x110, id);
    }
    else if (c == 's' && sscanf(line, "s %d", &id) == 1) {
      wl_display_roundtrip(display);
      usleep(id * 1000);
    }
    wl_display_roundtrip(display);
  }
  return 0;
}
