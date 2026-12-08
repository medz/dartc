#include "integer_registers.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  int64_t result = signedWords(INT32_MIN, INT64_C(0x100000007), -3, 4,
                               5, -6, -7, -8);
  printf("%" PRId64 " %" PRId64 "\n", result, waitForNonnegative(41));
  return result != INT64_C(-6442450946);
}
