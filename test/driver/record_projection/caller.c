#include "sum.h"
#include <inttypes.h>
#include <stdio.h>

int main(int argc, char **argv) {
  for (int i = 1; i + 1 < argc; i += 2) {
    int64_t a = strtoimax(argv[i], NULL, 10);
    int64_t b = strtoimax(argv[i + 1], NULL, 10);
    printf("%" PRId64 "\n", sum(a, b));
  }
  return 0;
}
