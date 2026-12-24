#include "types.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  int64_t durations = show(0), buffers = show(1);
  printf("%" PRId64 " %" PRId64 "\n", durations, buffers);
  return 0;
}
