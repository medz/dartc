#include "roots.h"
#include <stdio.h>

int main(void) {
  double a = dependent(8000000, 65536);
  double b = independent(8000000, 81);
  long long c = (long long)alongside(8000000, 7812);
  printf("%g %g %lld\n", a, b, c);
  return 0;
}
