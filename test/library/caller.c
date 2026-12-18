#include "steps.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  // Each call builds a fresh list; earlier lists become garbage.
  int64_t total = 0;
  for (int64_t n = 0; n < 2000; n++) {
    total += list_sum(n);
  }
  printf("%" PRId64 " %" PRId64 " %" PRId32 " %" PRId64 " %" PRId64 "\n",
         (int64_t)step(2, 3), (int64_t)step(INT64_MAX, 1),
         narrow_step(INT32_MAX, 1), total, (int64_t)list_sums(100));
  return 0;
}
