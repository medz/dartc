#include <stdint.h>

// Positive i and j are bounded by limit at each access. Neither
// twice the limit nor the last increment can overflow.
int64_t sieve(uint8_t *composite, int64_t limit) {
  int64_t count = 0;
  for (int64_t i = 2; i <= limit; i++) {
    if (composite[i]) continue;
    count++;
    for (int64_t j = i + i; j <= limit; j += i) composite[j] = 1;
  }
  return count;
}
