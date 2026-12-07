#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>

int64_t step(int64_t x, int64_t y) {
  int64_t z = x + y;
  return z < 0 ? y : z;
}

int main(int argc, char *argv[]) {
  (void)argv;
  printf("%" PRId64 "\n", step(argc - 1, -1));
  return 0;
}
