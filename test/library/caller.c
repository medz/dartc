#include "steps.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  printf("%" PRId64 " %" PRId64 " %" PRId32 "\n", (int64_t)step(2, 3),
         (int64_t)step(INT64_MAX, 1), narrow_step(INT32_MAX, 1));
  return 0;
}
