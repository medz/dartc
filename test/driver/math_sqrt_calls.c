#include "math_sqrt_calls.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  double shadow = choose(81, -1, 25);
  double integer = choose(81, 9, 25);
  double nested = choose(81, 16, 25);
  printf("%g %g %g %" PRId64 " %g\n", shadow, integer, nested,
         (int64_t)visits(), getterRoot());
  return 0;
}
