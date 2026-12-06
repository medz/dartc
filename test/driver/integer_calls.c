#include "integer_calls.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  for (int i = 1; i + 1 < argc; i += 2) {
    int64_t x = strtoll(argv[i], NULL, 10);
    int64_t y = strtoll(argv[i + 1], NULL, 10);
    printf("%" PRId64 " %" PRId64 "\n", (int64_t)step(x, y),
           (int64_t)observedStep(x, y));
  }
  printf("calls=%" PRId64 "\n", (int64_t)invocationCount());
  return 0;
}
