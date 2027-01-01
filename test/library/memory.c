#include <stdlib.h>

#include "memory.h"

int main(void) {
  for (int i = 0; i < 100; i++) free(block(i * 100));
  return 0;
}
