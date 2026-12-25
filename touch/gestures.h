/* What fingers mean. Knows nothing of Wayland or X11: it is told where fingers are, and says what
 * the mouse would have done through `out`. */
#ifndef GESTURES_H
#define GESTURES_H

#include <stdint.h>
#include <string.h>

#define MOVE_START 10.0 /* pixels a finger may tremble before it counts as a drag */
#define HOLD_MS 350u
#define MAX_FINGERS 10

enum mouse_button { LEFT, MIDDLE, RIGHT };

struct output {
  void (*focus)(void *window, double x, double y); /* the mouse is in this window now */
  void (*move)(double x, double y);
  void (*button)(enum mouse_button button, int down);
  /* Two fingers: the middle between them moved to x, y; they are `spread` times as far apart as
   * when they went down. */
  void (*two_begin)(void *window, double x, double y);
  void (*two_move)(double x, double y, double spread);
  void (*two_end)(void);
};

struct finger {
  int id, down;
  double x, y;
};
static struct finger fingers[MAX_FINGERS];
static const struct output *out; /* NULL: Blender has no mouse we could speak for */
static void *window; /* the one the first finger went down in */
static enum { IDLE, PRESSED, DRAG, TWO, DONE } state;
static enum mouse_button held; /* the button of this drag */
static uint32_t start_time, last_time;
static double start_x, start_y, last_x, last_y, start_distance;

static double length(double x, double y) /* (hypot would need a newer glibc) */
{
  return __builtin_sqrt(x * x + y * y);
}

static struct finger *find(int id)
{
  for (int i = 0; i < MAX_FINGERS; i++) {
    if (fingers[i].down && fingers[i].id == id) {
      return &fingers[i];
    }
  }
  return NULL;
}

/* How many fingers are down; the first two of them in `two`. */
static int count(struct finger *two[2])
{
  int n = 0;
  for (int i = 0; i < MAX_FINGERS; i++) {
    if (fingers[i].down) {
      if (n < 2) {
        two[n] = &fingers[i];
      }
      n++;
    }
  }
  return n;
}

static double middle(struct finger *two[2], double *x, double *y) /* returns the distance */
{
  double distance = length(two[0]->x - two[1]->x, two[0]->y - two[1]->y);
  *x = (two[0]->x + two[1]->x) / 2;
  *y = (two[0]->y + two[1]->y) / 2;
  return distance < 1 ? 1 : distance;
}

static void finish(void)
{
  if (out && state == DRAG) {
    out->button(held, 0);
  }
  if (out && state == TWO) {
    out->two_end();
  }
  state = DONE;
}

static void fingers_forget(void)
{
  finish();
  memset(fingers, 0, sizeof(fingers));
}

static void finger_down(void *on, uint32_t time, int id, double x, double y)
{
  struct finger *two[2];
  int n = count(two);
  if (!out || !on || n == MAX_FINGERS || (n && on != window)) {
    return;
  }
  last_time = time;
  for (int i = 0; i < MAX_FINGERS; i++) {
    if (!fingers[i].down) {
      fingers[i] = (struct finger){id, 1, x, y};
      break;
    }
  }
  if (n == 0) {
    window = on;
    state = PRESSED;
    start_time = time;
    start_x = last_x = x, start_y = last_y = y;
    out->focus(window, x, y);
    out->move(x, y);
  }
  else if (n == 1 && (state == PRESSED || (state == DRAG && held == MIDDLE))) {
    finish();
    state = TWO;
    count(two);
    start_distance = middle(two, &x, &y);
    out->move(x, y);
    out->two_begin(window, x, y);
  }
}

static void finger_move(uint32_t time, int id, double x, double y)
{
  struct finger *f = find(id);
  if (!out || !f) {
    return;
  }
  last_time = time;
  f->x = x, f->y = y;
  if (state == PRESSED && length(x - start_x, y - start_y) >= MOVE_START) {
    state = DRAG;
    held = time - start_time >= HOLD_MS ? LEFT : MIDDLE;
    out->button(held, 1);
  }
}

/* All fingers that moved together have been told: pass it on as one move. */
static void fingers_frame(void)
{
  struct finger *two[2];
  int n = count(two);
  if (!out) {
    return;
  }
  if (state == DRAG && n && (two[0]->x != last_x || two[0]->y != last_y)) {
    last_x = two[0]->x, last_y = two[0]->y;
    out->move(last_x, last_y);
  }
  else if (state == TWO && n >= 2) {
    double x, y, distance = middle(two, &x, &y);
    out->two_move(x, y, distance / start_distance);
  }
}

static void finger_up(uint32_t time, int id)
{
  struct finger *f = find(id);
  if (!f) {
    return;
  }
  f->down = 0;
  last_time = time;
  if (out && state == PRESSED) {
    enum mouse_button button = time - start_time >= HOLD_MS ? RIGHT : LEFT;
    out->button(button, 1);
    out->button(button, 0);
  }
  finish(); /* a finger that stays down after this does nothing more */
}

#endif
