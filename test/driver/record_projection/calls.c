#include "calls.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  for (int i = 1; i + 1 < argc; i += 2) {
    int64_t x = strtoimax(argv[i], NULL, 10);
    int64_t y = strtoimax(argv[i + 1], NULL, 10);
    printf("%" PRId64 " %" PRId64 "\n", (int64_t)first(x, y),
           (int64_t)consume(x, y));
  }
  return 0;
}
