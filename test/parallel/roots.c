#include "roots.h"
#include <stdio.h>

int main(void) {
  double a = dependent(8000000, 65536);
  double b = independent(8000000, 81);
  printf("%g %g\n", a, b);
  return 0;
}
