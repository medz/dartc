#include "cells.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

extern uint64_t sum(Cell *);
enum { chunk = 65536, line = 128, granule = 16 };
static const size_t reserve = (size_t)1 << 33;
static Heap h;
static Cell **bottom, *first, *token;
static uint8_t *lines, *end;
static size_t occupied, budget = chunk, threshold;
#ifdef MIXED
static size_t spent;
#endif

static uint8_t *mark(Cell *p) {
  return h.marks + ((uint8_t *)p - h.base) / granule;
}
static void visit(Cell *p) {
  if (p && !*mark(p)) { *mark(p) = 1; *h.top++ = p; }
}
static void cover(uint8_t *p) {
  uint8_t *m = lines - (p - h.base) / line;
  *m = 1;
}
static void hole(uint8_t *p) {
  while (p < end && lines[-((p - h.base) / line)]) p += line;
  h.cursor = p;
  while (p < end && !lines[-((p - h.base) / line)]) p += line;
  h.limit = p;
#ifdef MIXED
  spent += h.limit - h.cursor;
#endif
}
static void collect(Cell *partial) {
  size_t extent = end - h.base;
#ifdef MIXED
  if (threshold > spent / 8) threshold -= spent / 8;
  else threshold = 0;
  spent = 0;
#else
  size_t before = occupied;
#endif
  int full = occupied >= threshold;
  if (full) {
    memset(h.marks - extent / line, 0, extent / line + extent / granule);
    occupied = 0;
    h.top = bottom;
  }
  visit(first);
  visit(token);
  visit(partial);
  while (h.top != bottom) {
    Cell *p = *--h.top;
    if (*mark(p) == 2) *mark(p) = 1;
    else {
      occupied += sizeof(Cell);
      cover((uint8_t *)p);
      cover((uint8_t *)(p + 1) - 1);
    }
    if (p->tag == 2) visit(p->u.next);
    visit(p->link);
  }
  if (full) threshold = 2 * occupied;
#ifdef MIXED
  size_t cap = occupied / granule + 8 * chunk;
  budget += 8 * occupied;
  if (budget > cap) budget = cap;
#else
  if (occupied > before && 8 * (occupied - before) > budget)
    budget = 8 * (occupied - before);
#endif
  size_t need = (occupied + budget + chunk - 1) / chunk * chunk;
  if (need > reserve) need = reserve;
  if (need > extent) end = h.base + need;
  hole(h.base);
}
void refill(Cell *partial, size_t bytes) {
  int collected = 0;
  while ((size_t)(h.limit - h.cursor) < bytes) {
    if (h.limit < end) hole(h.limit);
#ifdef MIXED
    else if (!collected && spent >= budget)
#else
    else if (!collected)
#endif
    { collect(partial); collected = 1; }
    else {
      if ((size_t)(end - h.base) >= reserve) abort();
#ifdef MIXED
      h.cursor = end;
      spent += chunk;
#endif
      h.limit = end += chunk;
    }
  }
}
#ifdef MIXED
Cell *publish(Cell *slot, Cell *head, Cell *proof) {
  slot->u.value++;
  slot->link = head;
  uint8_t *m = mark(slot);
  if (*m == 1) { *m = 2; *h.top++ = slot; }
  return head ? proof : NULL;
}
#else
static uint64_t round_trip(Cell *slot, uint64_t n) {
  if (!slot) return 0;
  install(&h, slot, n);
  uint64_t rest = round_trip(slot->u.next, n);
  return rest + sum(slot->link);
}
#endif
int main(void) {
  h.base = mmap(NULL, 2 * reserve + reserve / line + reserve / granule,
      PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (h.base == MAP_FAILED) return 1;
  h.cursor = h.base;
  h.limit = end = h.base + chunk;
  h.marks = h.base + reserve + reserve / line;
  lines = h.marks - 1;
  h.top = bottom = (Cell **)(h.marks + reserve / granule);
  uint64_t result = 0;
#ifdef MIXED
  spent = chunk;
  first = (Cell *)h.cursor;
  *first = (Cell){3, {.value = 0}, NULL};
  token = first + 1;
  *token = (Cell){1, {.value = UINT64_MAX}, NULL};
  h.cursor += 2 * sizeof(Cell);
  for (int i = 0; i < 40000; i++) {
    if (install(&h, first, 1001, token) != token) abort();
    result += sum(first->link);
  }
  result += first->u.value;
#else
  for (int i = 0; i <= 1000; i++) {
    if ((size_t)(h.limit - h.cursor) < sizeof(Cell)) refill(NULL, sizeof(Cell));
    Cell *s = (Cell *)h.cursor;
    h.cursor += sizeof(Cell);
    *s = (Cell){2, {.next = first}, NULL};
    first = s;
  }
  for (int i = 0; i < 300; i++) result += round_trip(first, 40);
#endif
  printf("%llu\n", (unsigned long long)result);
  return 0;
}
