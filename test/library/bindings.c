#include "bindings.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  int64_t first = deposit(1);
  printf("%" PRId64 " %" PRId64 "\n", first, deposit(4));
  return 0;
}
