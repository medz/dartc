#include "scoped.h"
#include <stdio.h>

static int64_t sum(int64_t n) {
  int64_t total = 0;
  while (n > 0) total += n--;
  return total;
}

int main(int argc, char **argv) {
#ifdef WITNESS
  void *kept = malloc(32);
#endif
  int64_t total = exercises(free, 1, 19);
  int64_t n = argc == 2 ? 60000000 : 6;
  total += n + (sum(n) - sum(n-1));
  total += exercises(free, REPEATS, REPEATS-1);
  printf("%lld\n", (long long)total);
#ifdef WITNESS
  closeLease(kept);
#endif
  return 0;
}
