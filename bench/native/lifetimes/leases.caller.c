#include "leases.h"
#include <stdio.h>
#include <sys/mman.h>

// A group is dead when the last exercise returns. No Dart object or
// native pointer in a group is needed by any later exercise.
enum { initial = 65536 / sizeof(Lot), capacity = 8 * 65536 / sizeof(Lot) };
typedef struct { Lot objects[capacity]; Obligation *roots[capacity+3]; } Arena;

static void collect(Manager *m, Lease *live) {
  Obligation **out = m->first;
  for (Obligation **p = m->first; p != m->end; ++p) {
    Obligation *e = *p;
#ifdef WITNESS
    if (e->target == live) {
      *out++ = e;
      continue;
    }
#endif
    void (*release)(void *) = e->release;
    e->release = NULL;
    e->target = NULL;
    m->bytes -= e->bytes;
    e->bytes = 0;
    release(e->token);
  }
  m->keyed = m->first;
  m->end = out;
}

static int64_t sum(int64_t n) {
  int64_t total = 0;
  while (n > 0) total += n--;
  return total;
}

int main(int argc, char **argv) {
  Arena *a = mmap(NULL, sizeof(Arena), PROT_READ | PROT_WRITE,
                  MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (a == MAP_FAILED) abort();
  Manager manager = {free, 0, a->roots, a->roots, a->roots};
  Lease *live = NULL;
#ifdef WITNESS
  Lease witness = {1, 19};
  live = &witness;
  Obligation kept = {2, live, live, &manager, free, malloc(32), 32};
  *manager.end++ = &kept;
  manager.bytes += kept.bytes;
#endif
  Lot *slot = a->objects, *limit = slot + initial;
  int64_t total = exercise(&manager, slot++, 19);
  int64_t n = argc == 2 ? 60000000 : 6;
  total += n + (sum(n) - sum(n-1));
  for (int64_t i = REPEATS; i > 0; --i) {
    if (slot == limit) {
      collect(&manager, live);
      slot = a->objects;
      limit = slot + capacity;
    }
    total += exercise(&manager, slot++, i-1);
  }
#ifdef WITNESS
  total += witness.id - 19;
#endif
  printf("%lld\n", (long long)total);
  collect(&manager, NULL);
  return manager.bytes != 0;
}
