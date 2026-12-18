#include "objects.h"

int64_t area(Obj *s) {
  return s->value * (s->tag == RECT ? s->tail->h : s->value);
}
int64_t side(Obj *s) { return s->value; }
Obj *larger(Obj *a, Obj *b) { return area(a) < area(b) ? b : a; }
int64_t second(Obj *n) {
  Obj *next = n->tail->next;
  return next ? next->value : -1;
}
int64_t linkObjects(Obj *a, Obj *b, Roots *heap) {
  a->tail->next = b;
  uint8_t *mark = heap->marks + ((uint8_t *)a - heap->base) / 16;
  if (*mark == 1) {
    *mark = 2;
    *heap->top++ = a;
  }
  return a->value;
}
