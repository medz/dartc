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
static void setup(void) {
  heap.base = mmap(NULL, 2 * reserve + reserve / line + reserve / granule,
      PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (heap.base == MAP_FAILED) abort();
  cursor = heap.base;
  limit = end = heap.base + chunk;
  spent = chunk;
  heap.marks = heap.base + reserve + reserve / line;
  lines = heap.marks - 1;
  heap.top = bottom = (Obj **)(heap.marks + reserve / granule);
}
