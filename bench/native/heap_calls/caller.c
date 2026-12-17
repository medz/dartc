#include "objects.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
enum { chunk = 65536, line = 128, granule = 16 };
static const size_t reserve = (size_t)1 << 33;
static Roots heap;
static Obj **bottom, *kept, *list;
static uint8_t *lines, *cursor, *limit, *end;
static size_t occupied, spent, budget = chunk, threshold;

static uint8_t *mark(Obj *o) {
  return heap.marks + ((uint8_t *)o - heap.base) / granule;
}
static void visit(Obj *o) {
  if (o && !*mark(o)) { *mark(o) = 1; *heap.top++ = o; }
}
static void hole(uint8_t *p) {
  while (p < end && lines[(heap.base - p) / line]) p += line;
  cursor = p;
  while (p < end && !lines[(heap.base - p) / line]) p += line;
  limit = p;
  spent += limit - cursor;
}
static void collect(Obj *local) {
  size_t extent = end - heap.base;
  threshold = threshold <= spent / 8 ? 0 : threshold - spent / 8;
  spent = 0;
  int full = occupied >= threshold;
  if (full) {
    memset(heap.marks - extent / line, 0, extent / line + extent / granule);
    occupied = 0;
    heap.top = bottom;
  }
  visit(kept);
  visit(list);
  visit(local);
  while (heap.top != bottom) {
    Obj *o = *--heap.top;
    if (*mark(o) == 2) *mark(o) = 1;
    else {
      size_t bytes = o->tag == SQUARE || o->tag == LOUD ? 16 : 24;
      occupied += bytes;
      size_t index = (uint8_t *)o - heap.base;
      *(lines - index / line) = 1;
      *(lines - (index + bytes - 1) / line) = 1;
    }
    if (o->tag == LINK || o->tag == NODE) visit(o->tail->next);
  }
  if (full) threshold = 2 * occupied;
  size_t cap = occupied / granule + 8 * chunk;
  budget += 8 * occupied;
  if (budget > cap) budget = cap;
  size_t need = (occupied + budget + chunk - 1) / chunk * chunk;
  if (need > reserve) need = reserve;
  if (need > extent) end = heap.base + need;
  hole(heap.base);
}
__attribute__((cold)) static void refill(Obj *local, size_t n) {
  int collected = 0;
  while ((size_t)(limit - cursor) < n) {
    if (limit < end) hole(limit);
    else if (!collected && spent >= budget) {
      collect(local);
      collected = 1;
    } else {
      if ((size_t)(end - heap.base) >= reserve) abort();
      cursor = end;
      spent += chunk;
      limit = end += chunk;
    }
  }
}
static Obj *make(int tag, Obj *local) {
  size_t n = tag == SQUARE || tag == LOUD ? 16 : 24;
  if ((size_t)(limit - cursor) < n) refill(local, n);
  Obj *o = (Obj *)cursor;
  cursor += n;
  o->tag = tag;
  o->value = 0;
  if (n > 16) o->tail->next = 0;
  return o;
}
static Obj quiet = { QUIET, 0 };
typedef struct { Obj *tone; } Box;
static int64_t level(Box b) { return b.tone->tag == QUIET ? 1 : 3; }
static uintptr_t identity(Obj *o) { return (uintptr_t)o; }
int main(void) {
  heap.base = mmap(NULL, 2 * reserve + reserve / line + reserve / granule,
      PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (heap.base == MAP_FAILED) return 1;
  cursor = heap.base;
  limit = end = heap.base + chunk;
  spent = chunk;
  heap.marks = heap.base + reserve + reserve / line;
  lines = heap.marks - 1;
  heap.top = bottom = (Obj **)(heap.marks + reserve / granule);
  kept = make(RECT, NULL);
  kept->value = 5;
  kept->tail->h = 7;
  int64_t total = identity(kept) == identity(kept) ? 0 : 1;
  for (int64_t i = 0; i < 2000000; ++i) {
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
  printf("%lld\n", (long long)total);
  return 0;
}
