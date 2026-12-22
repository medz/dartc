#include "language.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
  int32_t values[] = {1, 2, 6};
  setbuf(stdout, NULL);
  printf("%" PRId64 "\n", square(5));
  later(3);
  puts("back");
  int64_t batch[] = {5, 6, 7};
  deliver(batch, 3);
  printf("%" PRId64 "\n", batch[0]);
  printf("%g\n", mean(0.5, values, 3));
  limit(1);
  limit(3);
  puts("not reached");
  return 0;
}
