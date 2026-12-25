/* X11: a finger is the left mouse button there, unless a window asks for touch events. We ask, and
 * turn them into mouse events in the queue that Blender reads. X11 has no trackpad gestures, so two
 * fingers either move the view (Shift + middle button) or zoom (wheel), whichever starts first. */
#include <X11/Xlib.h>
#include <X11/extensions/XInput2.h>
#include <X11/keysym.h>

#define WHEEL_STEP 1.2 /* one step of the wheel zooms about this much */

static int (*real_next_event)(Display *, XEvent *);
static Window (*real_create_window)(Display *, Window, int, int, unsigned, unsigned, unsigned, int, unsigned,
                                    Visual *, unsigned long, XSetWindowAttributes *);
static int (*real_warp)(Display *, Window, Window, int, int, unsigned, unsigned, int, int);

static int xi_opcode; /* 0: no touch here */
static XIDeviceEvent now; /* the touch event being handled */
static XEvent made[16];
static int made_count;
static unsigned int x_state; /* buttons and Shift that we hold down */
static double x_x, x_y;
static double warp_x, warp_y; /* Blender moves the mouse when a drag reaches the edge; fingers stay */

static void make(int type, unsigned int detail)
{
  if (made_count == (int)(sizeof(made) / sizeof(*made))) {
    return;
  }
  XEvent *e = &made[made_count++];
  memset(e, 0, sizeof(*e));
  /* XKeyEvent and XButtonEvent are the same up to `detail`; XMotionEvent up to `state`. */
  e->xbutton.type = type;
  e->xbutton.serial = now.serial;
  e->xbutton.display = now.display;
  e->xbutton.window = now.event;
  e->xbutton.root = now.root;
  e->xbutton.time = now.time;
  e->xbutton.x = (int)(x_x + warp_x);
  e->xbutton.y = (int)(x_y + warp_y);
  e->xbutton.x_root = e->xbutton.x + (int)(now.root_x - now.event_x);
  e->xbutton.y_root = e->xbutton.y + (int)(now.root_y - now.event_y);
  e->xbutton.state = now.mods.effective | x_state;
  if (type == MotionNotify) {
    e->xmotion.is_hint = NotifyNormal;
    e->xmotion.same_screen = True;
  }
  else {
    e->xbutton.button = detail;
    e->xbutton.same_screen = True;
  }
}

static void x_focus(void *on, double x, double y)
{
  (void)on;
  x_x = x, x_y = y, warp_x = warp_y = 0;
}
static void x_move(double x, double y)
{
  x_x = x, x_y = y;
  make(MotionNotify, 0);
}
static void x_button(enum mouse_button which, int down)
{
  static const unsigned int buttons[] = {[LEFT] = Button1, [MIDDLE] = Button2, [RIGHT] = Button3};
  unsigned int mask = Button1Mask << (buttons[which] - 1);
  make(down ? ButtonPress : ButtonRelease, buttons[which]);
  x_state = down ? x_state | mask : x_state & ~mask;
  if (!down) {
    warp_x = warp_y = 0;
  }
}
static void x_shift(int down)
{
  make(down ? KeyPress : KeyRelease, XKeysymToKeycode(now.display, XK_Shift_L));
  x_state = down ? x_state | ShiftMask : x_state & ~ShiftMask;
}

static enum { UNDECIDED, MOVING, ZOOMING } two_mode;
static double two_x, two_y, wheel_at;

static void x_two_begin(void *on, double x, double y)
{
  (void)on;
  two_mode = UNDECIDED, two_x = x, two_y = y, wheel_at = 1;
}
static void x_two_move(double x, double y, double spread)
{
  if (two_mode == UNDECIDED) {
    double moved = length(x - two_x, y - two_y), pinched = __builtin_fabs(spread - 1) * start_distance / 2;
    if (moved < MOVE_START && pinched < MOVE_START) {
      return;
    }
    two_mode = moved >= pinched ? MOVING : ZOOMING;
    if (two_mode == MOVING) {
      x_shift(1);
      x_button(MIDDLE, 1);
    }
  }
  if (two_mode == MOVING) {
    x_move(x, y);
    return;
  }
  for (int i = 0; i < 4; i++) {
    int in = spread >= wheel_at * WHEEL_STEP;
    if (!in && spread > wheel_at / WHEEL_STEP) {
      break;
    }
    wheel_at = in ? wheel_at * WHEEL_STEP : wheel_at / WHEEL_STEP;
    make(ButtonPress, in ? Button4 : Button5);
    make(ButtonRelease, in ? Button4 : Button5);
  }
}
static void x_two_end(void)
{
  if (two_mode == MOVING) {
    x_button(MIDDLE, 0);
    x_shift(0);
  }
  two_mode = UNDECIDED;
}

static const struct output x11_output = {
    x_focus, x_move, x_button, x_two_begin, x_two_move, x_two_end,
};

/* Touchpads can report fingers too; those stay what they are. */
static int is_touchscreen(Display *display, int device)
{
  static int known_id = -1, known;
  if (device != known_id) {
    int n = 0;
    XIDeviceInfo *info = XIQueryDevice(display, device, &n);
    known_id = device, known = 0;
    for (int i = 0; info && n > 0 && i < info->num_classes; i++) {
      if (info->classes[i]->type == XITouchClass && ((XITouchClassInfo *)info->classes[i])->mode == XIDirectTouch) {
        known = 1;
      }
    }
    if (info) {
      XIFreeDeviceInfo(info);
    }
  }
  return known;
}

EXPORT int XNextEvent(Display *display, XEvent *event)
{
  int result = real_next_event(display, event);
  XGenericEventCookie *cookie = &event->xcookie;
  if (!xi_opcode || event->type != GenericEvent || cookie->extension != xi_opcode ||
      cookie->evtype < XI_TouchBegin || cookie->evtype > XI_TouchEnd || !XGetEventData(display, cookie)) {
    return result;
  }
  now = *(XIDeviceEvent *)cookie->data; /* (its pointers are not used) */
  XFreeEventData(display, cookie);
  if (!is_touchscreen(display, now.sourceid)) {
    return result;
  }
  made_count = 0;
  out = &x11_output;
  if (now.evtype == XI_TouchBegin) {
    finger_down((void *)now.event, now.time, now.detail, now.event_x, now.event_y);
  }
  else {
    finger_move(now.time, now.detail, now.event_x, now.event_y);
    fingers_frame();
    if (now.evtype == XI_TouchEnd) {
      finger_up(now.time, now.detail);
    }
  }
  /* The first event takes the place of this one, the rest goes back in the queue. If there is none,
   * Blender gets the touch event itself, which it ignores. */
  for (int i = made_count - 1; i > 0; i--) {
    XPutBackEvent(display, &made[i]);
  }
  if (made_count) {
    *event = made[0];
  }
  return result;
}

EXPORT Window XCreateWindow(Display *display, Window parent, int x, int y, unsigned int width, unsigned int height,
                            unsigned int border, int depth, unsigned int class, Visual *visual,
                            unsigned long valuemask, XSetWindowAttributes *attributes)
{
  static Display *asked;
  Window made_window = real_create_window(display, parent, x, y, width, height, border, depth, class, visual,
                                          valuemask, attributes);
  if (!asked) {
    int opcode, event, error, major = 2, minor = 2;
    asked = display;
    if (XQueryExtension(display, "XInputExtension", &opcode, &event, &error) &&
        XIQueryVersion(display, &major, &minor) == Success && (major > 2 || (major == 2 && minor >= 2))) {
      xi_opcode = opcode;
    }
  }
  if (made_window && xi_opcode && display == asked && parent == DefaultRootWindow(display)) {
    unsigned char bits[XIMaskLen(XI_LASTEVENT)] = {0};
    XIEventMask mask = {XIAllMasterDevices, sizeof(bits), bits};
    XISetMask(bits, XI_TouchBegin);
    XISetMask(bits, XI_TouchUpdate);
    XISetMask(bits, XI_TouchEnd);
    XISelectEvents(display, made_window, &mask, 1);
  }
  return made_window;
}

EXPORT int XWarpPointer(Display *display, Window from, Window to, int from_x, int from_y, unsigned int width,
                        unsigned int height, int x, int y)
{
  if (x_state && from == None && to == None) {
    warp_x += x, warp_y += y;
    return 1;
  }
  return real_warp(display, from, to, from_x, from_y, width, height, x, y);
}
