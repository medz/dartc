#include <stdint.h>
#ifdef WORKERS
int64_t mix(int64_t n, int64_t h) {
  while (n-- > 0) h = (h * 3 + 1) & 255;
  return h;
}
#elif defined(STATE)
extern int64_t step(int64_t);
int64_t accrue(int64_t old, int64_t i) { return (old * 31 + i) & 16777215; }
int64_t run(int64_t n) {
  int64_t sum = 0;
  for (int64_t i = 0; i < n; ++i) sum += step(i);
  return sum;
}
#elif defined(COLLECT)
#include "objects.h"
extern Obj *push(Obj *, int64_t);
int64_t read_value(Obj *p) { return p ? p->value : 0; }
int64_t run(int64_t n) {
  Obj *last = 0;
  int64_t sum = 0;
  for (int64_t i = 0; i < n; ++i) {
    Obj *previous = i % 64 == 0 ? 0 : last;
    last = push(previous, i + 1);
    sum += read_value(previous) + last->value;
  }
  return sum;
}
#else
int64_t run(int64_t n) {
  int64_t balance = 17, sum = 0;
  for (int64_t i = 0; i < n; ++i) {
    balance = (balance * 31 + i) & 16777215;
    sum += balance;
  }
  return sum + balance;
}
#endif
