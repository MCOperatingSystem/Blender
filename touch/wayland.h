/* Wayland: Blender's own input handlers are called with what the fingers mean. They are seen when
 * Blender hands them to libwayland-client. Everything happens in the thread that reads Wayland
 * events, as usual. */
#include <math.h>
#include <wayland-client-protocol.h>
#include "pointer-gestures.h"

#define KEY_LEFTSHIFT 42
#define SHIFT_MASK 1u
/* Measured: Blender zooms by exp(1.74 * (scale - 1)). This makes things grow with the fingers. */
#define PINCH_SPEED 1.74

typedef int (*add_listener_fn)(struct wl_proxy *, void (**)(void), void *);
static add_listener_fn real_add_listener;
static const char *(*get_class)(struct wl_proxy *);
static uint32_t (*get_version)(struct wl_proxy *);

/* Blender's handlers and what it was last told. (One seat: the first one that has touch.) */
static const struct wl_seat_listener *seat;
static const struct wl_pointer_listener *ptr;
static void *ptr_data;
static struct wl_pointer *ptr_proxy;
static const struct wl_keyboard_listener *kbd;
static void *kbd_data;
static struct wl_keyboard *kbd_proxy;
static const struct zwp_pointer_gesture_pinch_v1_listener *pinch;
static void *pinch_data;
static struct zwp_pointer_gesture_pinch_v1 *pinch_proxy;

static struct wl_surface *real_focus, *told_focus; /* where the mouse is / where Blender thinks */
static struct wl_surface *kbd_focus;
static uint32_t mods[4];

/* ---- telling Blender ---- */

static void frame(void)
{
  if (ptr->frame && get_version((struct wl_proxy *)ptr_proxy) >= 5) {
    ptr->frame(ptr_data, ptr_proxy);
  }
}

static void focus(uint32_t serial, struct wl_surface *surface, double x, double y)
{
  if (told_focus == surface) {
    return;
  }
  if (told_focus) {
    ptr->leave(ptr_data, ptr_proxy, serial, told_focus);
    frame();
  }
  told_focus = surface;
  if (surface) {
    ptr->enter(ptr_data, ptr_proxy, serial, surface, wl_fixed_from_double(x), wl_fixed_from_double(y));
    frame();
  }
}

static void move_to(uint32_t time, double x, double y)
{
  ptr->motion(ptr_data, ptr_proxy, time, wl_fixed_from_double(x), wl_fixed_from_double(y));
  frame();
}

static void press(uint32_t serial, uint32_t time, uint32_t which, int down)
{
  ptr->button(ptr_data, ptr_proxy, serial, time, which, down);
  frame();
}

static double rest_x, rest_y; /* Blender scrolls by whole pixels: the rest waits for the next time */

static void scroll_axis(uint32_t time, uint32_t axis, double *rest)
{
  double whole = __builtin_trunc(*rest);
  if (whole == 0) {
    return;
  }
  *rest -= whole;
  /* The content follows the fingers, so scroll the other way. */
  ptr->axis(ptr_data, ptr_proxy, time, axis, wl_fixed_from_double(-whole));
}

static void scroll(uint32_t time, double dx, double dy)
{
  rest_x += dx, rest_y += dy;
  if (__builtin_trunc(rest_x) == 0 && __builtin_trunc(rest_y) == 0) {
    return;
  }
  ptr->axis_source(ptr_data, ptr_proxy, WL_POINTER_AXIS_SOURCE_FINGER);
  scroll_axis(time, WL_POINTER_AXIS_HORIZONTAL_SCROLL, &rest_x);
  scroll_axis(time, WL_POINTER_AXIS_VERTICAL_SCROLL, &rest_y);
  frame();
}

static int shift_down;
static void shift(uint32_t serial, uint32_t time, int down)
{
  if (down == shift_down || !kbd || (down && (!kbd_focus || (mods[0] & SHIFT_MASK)))) {
    return;
  }
  shift_down = down;
  kbd->key(kbd_data, kbd_proxy, serial, time, KEY_LEFTSHIFT, down);
  kbd->modifiers(kbd_data, kbd_proxy, serial, mods[0] | (down ? SHIFT_MASK : 0), mods[1], mods[2], mods[3]);
}

/* ---- what the gestures ask for ---- */

static uint32_t last_serial;
static double pair_x, pair_y, pinch_start; /* pinch_start: 0 while the fingers only move */

static void out_focus(void *surface, double x, double y)
{
  focus(last_serial, surface, x, y);
}
static void out_move(double x, double y)
{
  move_to(last_time, x, y);
}
static void out_button(enum mouse_button which, int down)
{
  static const uint32_t codes[] = {[LEFT] = 0x110, [RIGHT] = 0x111, [MIDDLE] = 0x112};
  press(last_serial, last_time, codes[which], down);
}
static void out_two_begin(void *surface, double x, double y)
{
  (void)surface;
  pair_x = x, pair_y = y, pinch_start = 0;
  rest_x = rest_y = 0;
}
static void out_two_move(double x, double y, double spread)
{
  if (pinch && !pinch_start && __builtin_fabs(spread - 1) * start_distance >= MOVE_START) {
    pinch_start = spread;
    pinch->begin(pinch_data, pinch_proxy, last_serial, last_time, window, 2);
  }
  /* Blender zooms only without Shift, and moves the view only with it. */
  if (pinch_start) {
    shift(last_serial, last_time, 0);
    pinch->update(pinch_data, pinch_proxy, last_time, 0, 0,
                  wl_fixed_from_double(1.0 + log(spread / pinch_start) / PINCH_SPEED), 0);
  }
  if (x != pair_x || y != pair_y) {
    shift(last_serial, last_time, 1);
    scroll(last_time, x - pair_x, y - pair_y);
    pair_x = x, pair_y = y;
  }
}
static void out_two_end(void)
{
  if (pinch_start && pinch) {
    pinch->end(pinch_data, pinch_proxy, last_serial, last_time, 0);
  }
  pinch_start = 0;
  shift(last_serial, last_time, 0);
}

static const struct output wayland_output = {
    out_focus, out_move, out_button, out_two_begin, out_two_move, out_two_end,
};

/* ---- fingers, from the compositor ---- */

static void touch_down(void *data, struct wl_touch *touch, uint32_t serial, uint32_t time,
                       struct wl_surface *surface, int32_t id, wl_fixed_t x, wl_fixed_t y)
{
  (void)data, (void)touch;
  last_serial = serial;
  finger_down(surface, time, id, wl_fixed_to_double(x), wl_fixed_to_double(y));
}
static void touch_motion(void *data, struct wl_touch *touch, uint32_t time, int32_t id, wl_fixed_t x, wl_fixed_t y)
{
  (void)data, (void)touch;
  finger_move(time, id, wl_fixed_to_double(x), wl_fixed_to_double(y));
}
static void touch_frame(void *data, struct wl_touch *touch)
{
  (void)data, (void)touch;
  fingers_frame();
}
static void touch_up(void *data, struct wl_touch *touch, uint32_t serial, uint32_t time, int32_t id)
{
  (void)data, (void)touch;
  last_serial = serial;
  finger_up(time, id);
}
static void touch_cancel(void *data, struct wl_touch *touch)
{
  (void)data, (void)touch;
  fingers_forget();
}
static void touch_shape(void *d, struct wl_touch *t, int32_t id, wl_fixed_t a, wl_fixed_t b)
{
  (void)d, (void)t, (void)id, (void)a, (void)b;
}
static void touch_orientation(void *d, struct wl_touch *t, int32_t id, wl_fixed_t a)
{
  (void)d, (void)t, (void)id, (void)a;
}

static const struct wl_touch_listener touch_listener = {
    .down = touch_down,
    .up = touch_up,
    .motion = touch_motion,
    .frame = touch_frame,
    .cancel = touch_cancel,
    .shape = touch_shape,
    .orientation = touch_orientation,
};

/* ---- the real mouse and keyboard: passed on, while we remember where they are ---- */

static void my_enter(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y)
{
  real_focus = told_focus = s;
  ptr->enter(d, p, serial, s, x, y);
}
static void my_leave(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s)
{
  real_focus = NULL;
  if (!s || told_focus == s) {
    told_focus = NULL;
    ptr->leave(d, p, serial, s);
  }
}
static void my_motion(void *d, struct wl_pointer *p, uint32_t time, wl_fixed_t x, wl_fixed_t y)
{
  if (real_focus && told_focus != real_focus) {
    focus(last_serial, real_focus, wl_fixed_to_double(x), wl_fixed_to_double(y));
  }
  ptr->motion(d, p, time, x, y);
}
static void my_capabilities(void *d, struct wl_seat *s, uint32_t caps)
{
  if (!(caps & WL_SEAT_CAPABILITY_POINTER) || !(caps & WL_SEAT_CAPABILITY_TOUCH)) {
    fingers_forget();
  }
  if (!(caps & WL_SEAT_CAPABILITY_POINTER)) {
    out = NULL, ptr = NULL, pinch = NULL, real_focus = told_focus = NULL;
  }
  if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD)) {
    kbd = NULL, kbd_focus = NULL, shift_down = 0;
  }
  seat->capabilities(d, s, caps);
}
static void my_kbd_enter(void *d, struct wl_keyboard *k, uint32_t serial, struct wl_surface *s, struct wl_array *keys)
{
  kbd_focus = s;
  kbd->enter(d, k, serial, s, keys);
}
static void my_kbd_leave(void *d, struct wl_keyboard *k, uint32_t serial, struct wl_surface *s)
{
  shift(serial, last_time, 0);
  kbd_focus = NULL;
  kbd->leave(d, k, serial, s);
}
static void my_modifiers(void *d, struct wl_keyboard *k, uint32_t serial, uint32_t a, uint32_t b, uint32_t c, uint32_t g)
{
  mods[0] = a, mods[1] = b, mods[2] = c, mods[3] = g;
  kbd->modifiers(d, k, serial, a | (shift_down ? SHIFT_MASK : 0), b, c, g);
}

static struct wl_seat_listener my_seat;
static struct wl_pointer_listener my_ptr;
static struct wl_keyboard_listener my_kbd;

/* Stands in for wl_proxy_add_listener. */
static int wayland_add_listener(struct wl_proxy *proxy, void (**impl)(void), void *data)
{
  const char *class = get_class(proxy);
  static struct wl_seat *first_seat;
  static void *first_seat_data;
  if (!strcmp(class, "wl_seat") && (!first_seat || first_seat == (struct wl_seat *)proxy)) {
    first_seat = (struct wl_seat *)proxy, first_seat_data = data;
    seat = (const void *)impl;
    my_seat = *seat;
    my_seat.capabilities = my_capabilities;
    impl = (void *)&my_seat;
  }
  else if (data != first_seat_data) {
    /* another seat's devices: left alone */
  }
  else if (!strcmp(class, "wl_pointer")) {
    ptr = (const void *)impl, ptr_data = data, ptr_proxy = (void *)proxy;
    out = &wayland_output;
    my_ptr = *ptr;
    my_ptr.enter = my_enter, my_ptr.leave = my_leave, my_ptr.motion = my_motion;
    impl = (void *)&my_ptr;
  }
  else if (!strcmp(class, "wl_keyboard")) {
    kbd = (const void *)impl, kbd_data = data, kbd_proxy = (void *)proxy;
    my_kbd = *kbd;
    my_kbd.enter = my_kbd_enter, my_kbd.leave = my_kbd_leave, my_kbd.modifiers = my_modifiers;
    impl = (void *)&my_kbd;
  }
  else if (!strcmp(class, "zwp_pointer_gesture_pinch_v1")) {
    pinch = (const void *)impl, pinch_data = data, pinch_proxy = (void *)proxy;
  }
  else if (!strcmp(class, "wl_touch")) {
    impl = (void *)&touch_listener;
  }
  return real_add_listener(proxy, impl, data);
}

/* Blender looks this up with dlsym(); NULL if this libwayland can't be used. */
static void *wayland_hook(void *found, void *class_fn, void *version_fn)
{
  if (!found || !class_fn || !version_fn) {
    return found;
  }
  real_add_listener = found, get_class = class_fn, get_version = version_fn;
  return wayland_add_listener;
}
