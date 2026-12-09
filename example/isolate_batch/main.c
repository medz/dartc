#include <stdint.h>
#include <stdio.h>

#include "batch.h"

int main(void) {
  uint8_t input[][3] = {{'a', 'B', '!'}, {'!', 'z', 'Q'}};
  const uint8_t expected[][3] = {{'A', 'B', 0}, {0, 'Z', 'Q'}};
  uint8_t output[3] = {0xff, 0xff, 0xff};

  for (size_t batch = 0; batch < 2; ++batch) {
    uppercase_batch(input[batch], 3, output);
    for (size_t i = 0; i < 3; ++i) {
      if (output[i] != expected[batch][i]) {
        fprintf(stderr, "batch %zu, slot %zu: expected %u, got %u\n",
                batch + 1, i, (unsigned)expected[batch][i], (unsigned)output[i]);
        return 1;
      }
    }
    printf("batch %zu: %u %u %u\n", batch + 1,
           (unsigned)output[0], (unsigned)output[1], (unsigned)output[2]);
  }
  return 0;
}
