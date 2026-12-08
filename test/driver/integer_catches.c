#include "integer_catches.h"
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>

int main(void) {
  if (wide(INT32_MIN, INT64_C(4294967296), -1) != INT32_MAX ||
      wide(-3, INT64_MIN, 2) != INT64_MAX ||
      truncate(INT64_C(6442450944)) != INT32_MIN ||
      truncate(INT64_C(-4294967297)) != -1) return 1;
  int64_t normal = catchValue(9);
  int64_t caught = catchValue(-7);
  printf("normal=%" PRId64 " caught=%" PRId64 " changes=%" PRId64 "\n",
         normal, caught, (int64_t)changes());
  return 0;
}
