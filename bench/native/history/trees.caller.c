#include "tree.h"
#include <stdio.h>
#include <stdlib.h>
#ifndef MOST
#define MOST 16
#endif

static int64_t nodes(int depth) { return (2LL << depth) - 1; }

int main(void) {
  // The kept and transient trees are the only simultaneous roots.
  Tree *arena = malloc(2 * nodes(MOST) * sizeof(*arena));
  if (!arena) return 1;
#ifdef LAYERS
  Tree *kept = make(MOST, arena);
  Tree *next = kept + 1;
#else
  Tree *next = arena;
  Tree *kept = make(MOST, &next);
#endif
  for (int d = 4; d <= MOST; d += 4) {
    int64_t sum = 0;
    for (int i = 0; i < 1 << (MOST - d + EXTRA); i++) {
#ifdef LAYERS
      sum += count(make(d, next));
#else
      Tree *p = next;
      sum += count(make(d, &p));
#endif
    }
    printf("%d %lld\n", d, (long long)sum);
  }
  printf("%lld\n", (long long)count(kept));
  free(arena);
}
