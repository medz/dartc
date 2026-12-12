#include "features.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  int64_t result = 0;
  evaluate(3, &result);
  printf("%" PRId64 "\n", result);
  return 0;
}
