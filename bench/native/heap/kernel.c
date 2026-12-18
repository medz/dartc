#include "cells.h"
#include <stddef.h>
extern void refill(Cell *, size_t);

#ifdef MIXED
Cell *install(Heap *h, Cell *slot, uint64_t n, Cell *proof) {
#else
void install(Heap *h, Cell *slot, uint64_t n) {
#endif
  Cell *head = 0;
  uint64_t i = 0;
  while (i < n) {
    uint64_t count = n - i;
    if (count > 65536 / sizeof(Cell)) count = 65536 / sizeof(Cell);
    const size_t bytes = count * sizeof(Cell);
    if ((size_t)(h->limit - h->cursor) < bytes) refill(head, bytes);
    Cell *p = (Cell *)h->cursor;
    h->cursor += bytes;
    uint64_t until = i + count;
    do {
      *p = (Cell){1, {.value = ++i}, head};
      head = p++;
    } while (i != until);
  }
#ifdef MIXED
  return publish(slot, head, proof);
#else
  slot->link = head;
  uint8_t *m = h->marks + ((uint8_t *)slot - h->base) / 16;
  if (*m == 1) { *m = 2; *h->top++ = slot; }
#endif
}
uint64_t sum(Cell *node) {
  uint64_t total = 0;
  for (; node; node = node->link) total += node->u.value;
  return total;
}
