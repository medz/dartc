#include "places.h"
#include <stdio.h>

int main(void) {
  int first = bump(1), second = bump(1), other = bump(99);
  printf("%d %d %d\n", first, second, other);
}
