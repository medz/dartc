#include "math_sqrt.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    double value = root(strtod(argv[i], NULL));
    if (isnan(value))
      puts("nan");
    else
      printf("%a\n", value);
  }
  return 0;
}
