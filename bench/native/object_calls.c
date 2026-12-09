#include "exercise.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#ifndef CALLS
#define CALLS (1 << 20)
#endif
enum { inputs = 256, calls = CALLS };
static int64_t values[inputs], choices[inputs];

static uint64_t sum_calls(int count) {
  uint64_t sum = 0;
  for (int i = 0; i < count; ++i) {
    sum += (uint64_t)exercise(values[i % inputs], choices[i % inputs]);
  }
  return sum;
}

int main(int argc, char **argv) {
  if (argc != 3) return 1;
  uint64_t seed = strtoull(argv[1], NULL, 10), expected = 0;
  int workload = atoi(argv[2]);
  for (int i = 0; i < inputs; ++i) {
    seed = seed * UINT64_C(6364136223846793005) + 1;
    values[i] = (int64_t)((seed >> 32) % 65536) - 32768;
    choices[i] = workload < 2 ? ((seed >> 63) ? 1 : -1)
                              : (int64_t)((seed >> 16) & 255) - 128;
    switch (workload) {
      case 0: expected += (uint64_t)(values[i] * 2 + 10); break;
      case 1: expected += (uint64_t)(values[i] * 2 + (choices[i] > 0 ? 10 : 0)); break;
      case 2: expected += (uint64_t)(values[i] + choices[i]); break;
      case 3: expected += (uint64_t)(values[i] + (choices[i] > 0 ? choices[i] : -choices[i]) * 2); break;
      default: return 1;
    }
  }
  if (sum_calls(calls / 16) != expected * (calls / 16 / inputs)) return 2;
  uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  uint64_t sum = sum_calls(calls);
  uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
  if (sum != expected * (calls / inputs)) return 3;
  printf("%.3f %" PRIu64 "\n", (double)elapsed / calls, sum);
}
