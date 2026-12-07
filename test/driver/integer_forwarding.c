#include "integer_forwarding.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  for (int i = 1; i + 1 < argc; i += 2) {
    int64_t x = strtoll(argv[i], NULL, 10);
    int64_t y = strtoll(argv[i + 1], NULL, 10);
    printf("%" PRId64 "\n", observe(x, y));
  }
  return 0;
}
