#include "workers.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  for (int i = 0; i < 3; ++i) printf("%" PRId64 "\n", counted(20));
}
