#include "exports.h"
#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#ifdef LOAD
#include <dlfcn.h>
#endif

_Static_assert(sizeof(struct Point) == 16 && _Alignof(struct Point) == 8, "Point");
_Static_assert(sizeof(struct Packet) == 16 && _Alignof(struct Packet) == 8 &&
               offsetof(struct Packet, factor) == 8, "Packet");
_Static_assert(sizeof(struct Triple) == 24 &&
               offsetof(struct Triple, weight) == 16, "Triple");
_Static_assert(sizeof(struct Stamp) == 9 && _Alignof(struct Stamp) == 1 &&
               offsetof(struct Stamp, value) == 1, "Stamp");

int main(int argc, char **argv) {
#ifdef LOAD
  assert(argc == 2);
  void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  assert(library);
  // Take the pointer types directly from the generated header.
#define BIND(name) __typeof__(&name) name = dlsym(library, #name); assert(name)
  BIND(math_add);
  BIND(point_move);
  BIND(buffer_step);
  BIND(edit_packet);
  BIND(translate);
  BIND(replace);
  BIND(update);
  BIND(change);
  BIND(echo);
  BIND(overflow);
  BIND(increment);
  BIND(store);
  BIND(narrow);
#endif
  assert(math_add(40, 2) == 42 && math_add(INT64_MAX, 1) == INT64_MIN);
  struct Point p = {-4, 15}, q = point_move(p, 7, -3);
  assert(p.x == -4 && p.y == 15 && q.x == 3 && q.y == 12);

  // The caller retains the buffer and the two surrounding words.
  int64_t buf[] = {-3, 0, 89};
  int64_t *same = buffer_step(buf, 45);
  assert(same == buf && buf[0] == -3 && buf[1] == 42 && buf[2] == 89);
  same[0] = 50;
  assert(buffer_step(same, -1) == buf && buf[1] == 49);

  struct Packet a = {{.word = 99}, -2.0};
  struct Packet b = edit_packet(a, -4, 3.5);
  assert(b.bits.word == 95 && b.factor == 3.5 && a.bits.word == 99);
  struct Triple m = {p, 6}, n = translate(m, 9);
  assert(n.pos.x == 5 && n.pos.y == 15 && n.weight == 21 && m.weight == 6);
  struct Vec v = replace((struct Vec){-0.0, 8.5}, -3.125);
  assert(signbit(v.x) && v.y == -3.125);
  struct Stamp s = update((struct Stamp){250, 100}, -49);
  assert(s.tag == 250 && s.value == 301);
  struct Floats o = change((struct Floats){1.5, -7.5, 2.5}, -2.25);
  assert(o.x == -2.25 && o.y == -7.5 && o.z == 1.5);
  assert(echo(-3.25) == -3.25);
  assert(increment(INT32_MAX) == INT32_MIN);
  int64_t wide = 0;
  store(&wide, UINT32_MAX);
  assert(wide == INT64_C(4294967296));
  uint32_t u = 0;
  assert(narrow(&u, -5) == 4294967291 && u == 4294967291);
  assert(overflow(1, 2, 3, 4, 5, 6, 7, 8, 250, s, -1000, p) == -784);
#ifdef LOAD
  assert(dlclose(library) == 0);
#endif
  printf("%lld\n", (long long)buf[1]);
}
