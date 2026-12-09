#include <inttypes.h>
#include <stdio.h>
#include "add.h"

int main(void) {
  printf("%" PRId32 "\n", staged_add(19, -23));
  return 0;
}
