// Compile once per entry so the timed loop calls the Dart export directly.
#ifndef ENTRY_HEADER
#define ENTRY_HEADER "integer_steps.h"
#endif
#include ENTRY_HEADER
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#ifndef ENTRY
#define ENTRY step
#endif

enum { input_count = 256, batches = 1 << 21 };
static int64_t input[input_count];

static uint64_t run(int independent, int count) {
  int64_t lane[8] = {1, 2, 3, 4, 5, 6, 7, 8};
  for (int i = 0; i < count; ++i) {
    const int64_t *next = &input[(8 * i) % input_count];
    if (independent) {
      for (int j = 0; j < 8; ++j) {
        lane[j] = ENTRY(lane[j], next[j]);
      }
    } else {
      for (int j = 0; j < 8; ++j) {
        lane[0] = ENTRY(lane[0], next[j]);
      }
    }
  }
  uint64_t checksum = 0;
  for (int j = 0; j < 8; ++j) {
    checksum = checksum * 31 + (uint64_t)lane[j];
  }
  return checksum;
}

int main(int argc, char **argv) {
  if (argc != 2 || (strcmp(argv[1], "chain") && strcmp(argv[1], "eight"))) {
    fputs("usage: integer_steps chain|eight\n", stderr);
    return 1;
  }
  int independent = !strcmp(argv[1], "eight");
  uint64_t state = 1;
  for (int i = 0; i < input_count; ++i) {
    state = state * UINT64_C(6364136223846793005) + 1;
    input[i] = (int64_t)state;
  }
  run(independent, batches / 8);
  uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  uint64_t checksum = run(independent, batches);
  uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
  printf("%.6f %016" PRIx64 "\n", (double)elapsed / (8 * batches), checksum);
}
