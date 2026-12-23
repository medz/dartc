#include "roots.h"
#include <stdio.h>
#include <stdlib.h>

int main(void) {
  double a = dependent(8000000, 65536);
  double b = independent(8000000, 81);
  long long c = (long long)alongside(8000000, 7812);
  uint32_t *lent = malloc(1200000 * sizeof(uint32_t));
  for (uint32_t i = 0; i < 1200000; i++) lent[i] = i;
  long long d = (long long)flipped(lent, 1200000);
  free(lent);
  printf("%g %g %lld %lld\n", a, b, c, d);
  return 0;
}
