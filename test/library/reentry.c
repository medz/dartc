#include "reentry.h"
#include <inttypes.h>
#include <stdio.h>

static int64_t enter(int64_t n) { return inner(n); }
static int64_t again(int64_t n) { return outer(enter, n + 1); }

int main(void) {
  // Both live lists span the C call to inner. The two sums in the
  // innermost outer cancel except for their length.
  for (int64_t i = 1; i <= 32; ++i) {
    if (outer(again, i) != i * (i + 1) / 2 - (i + 1)) return 1;
  }
  printf("%" PRId64 "\n", outer(enter, 33));
  return 0;
}
