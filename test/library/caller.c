#include "steps.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  // Check the signed result after Dart's wrap. Never overflow a C addition.
  const struct {
    int64_t x, y, sum, result;
  } cases[] = {
      {3, 4, 7, 7},
      {-6, 2, -4, 2},
      {-2, 2, 0, 0},
      {INT64_MAX, 1, INT64_MIN, 1},
      {INT64_MIN, -1, INT64_MAX, INT64_MAX},
  };
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; ++i) {
    const int64_t x = cases[i].x, y = cases[i].y;
    if (step(x, y) != cases[i].result || call_step(x, y) != cases[i].result ||
        direct_sum(x, y) != cases[i].sum || record_sum(x, y) != cases[i].sum) {
      fprintf(stderr, "wrong result for (%" PRId64 ", %" PRId64 ")\n", x, y);
      return 1;
    }
  }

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
