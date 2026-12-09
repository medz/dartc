#include "exercise.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  printf("%" PRId64 " %" PRId64 "\n", exercise(7, -2), exercise(7, 3));
}
