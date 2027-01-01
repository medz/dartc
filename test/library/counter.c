#include <stdio.h>

#include "counter.h"

int main(void) {
  long long first = count_on(3), second = count_on(2);
  end_counting();
  printf("%lld %lld %lld\n", first, second, (long long)count_on(1));
  return 0;
}
