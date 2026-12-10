#include "exercise.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

enum { inputs = 256, rounds = 2048 };
static int64_t left[inputs], right[inputs];

static uint64_t run(unsigned repeats) {
  uint64_t sum = 0;
  for (unsigned r = 0; r < repeats; ++r)
    for (int i = 0; i < inputs; ++i)
      sum += (uint64_t)exercise(left[i], right[i]);
  return sum;
}

int main(int argc, char **argv) {
  if (argc == 1) {
    if (exercise(INT64_MIN, INT64_MAX) != 1 || exercise(INT64_MAX, INT64_MIN) != 0 ||
        exercise(INT64_MIN, INT64_MIN) != 0 || exercise(-1, 0) != 1) return 1;
    puts("ok");
    return 0;
  }
  if (argc != 3) return 2;
  uint64_t seed = strtoull(argv[1], NULL, 10), expected = 0;
  const int workload = atoi(argv[2]);
  for (int i = 0; i < inputs; ++i) {
    seed = seed * UINT64_C(6364136223846793005) + 1;
    left[i] = (int64_t)(seed >> 16);
    right[i] = left[i] + (workload < 0 ? -1 : workload > 0 ? 1 : (int)(seed >> 62) - 1);
    expected += left[i] < right[i];
  }
  if (run(8) != expected * 8) return 3;
  const uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  const uint64_t total = run(rounds);
  const uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
  if (total != expected * rounds) return 4;
  printf("%.3f %" PRIu64 "\n", (double)elapsed / (inputs * rounds), total);
}
