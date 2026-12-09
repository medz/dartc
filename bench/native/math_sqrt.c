#include "math_sqrt.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static double sum_roots(const double *inputs, int count) {
  double sum = 0;
  for (int i = 0; i < count; ++i) sum += root(inputs[i % 256]);
  return sum;
}

int main(int argc, char **argv) {
  if (argc != 2) return 1;
  uint64_t seed = strtoull(argv[1], NULL, 10);
  double inputs[256];
  for (int i = 0; i < 256; ++i) {
    seed = seed * UINT64_C(6364136223846793005) + 1;
    inputs[i] = (double)(seed >> 11) * 0x1p-47;
  }
  enum { calls = 1 << 20 };
  double warm = sum_roots(inputs, calls / 16);
  uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  double sum = sum_roots(inputs, calls);
  uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
  printf("%.3f %a %a\n", (double)elapsed / calls, warm, sum);
}
