#include "arena.h"
#ifdef HOT
#include "hot.h"
#endif
#ifndef LENGTH
#define LENGTH 2000000
#endif

static Obj quiet = { QUIET, 0 };
typedef struct { Obj *tone; } Box;
static int64_t level(Box b) { return b.tone->tag == QUIET ? 1 : 3; }
static uintptr_t identity(Obj *o) { return (uintptr_t)o; }
int main(void) {
  setup();
#ifdef HOT
  write_integer(1);
#endif
  kept = make(RECT, NULL);
  kept->value = 5;
  kept->tail->h = 7;
  int64_t total = identity(kept) == identity(kept) ? 0 : 1;
  for (int64_t i = 0; i < LENGTH; ++i) {
    Obj *shape;
    if (!(i & 1)) {
      shape = make(RECT, NULL);
      shape->value = i % 50;
      shape->tail->h = 3;
    } else {
      shape = make(SQUARE, NULL);
      shape->value = i % 40;
    }
    total += area(shape);
    if (shape->tag == SQUARE) total += side(shape);
    Obj *other = make(RECT, shape);
    other->value = 2;
    other->tail->h = i % 60;
    total += area(larger(shape, other));
    total += area(larger(kept, shape));
    if (i % 100 == 0) list = NULL;
    Obj *node = make(NODE, NULL);
    node->value = i;
    node->tail->next = list;
    list = node;
    total += second(node);
    total += level((Box){i % 3 == 0 ? &quiet : make(LOUD, NULL)});
    Obj *from = make(LINK, NULL);
    from->value = i;
    Obj *to = make(LINK, from);
    to->value = i + 1;
    total += linkObjects(from, to, &heap);
    if (!from->tail->next) return 1;
    total += from->tail->next->value;
  }
#ifdef HOT
  write_integer(total);
#else
  printf("%lld\n", (long long)total);
#endif
  return 0;
}
