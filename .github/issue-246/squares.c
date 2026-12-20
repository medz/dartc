#include <stdint.h>

// Unsigned arithmetic gives the result bits even past INT64_MAX.
uint64_t squares(uint64_t n) {
  uint64_t sum = 0;
  for (uint64_t i = n; i != 0; --i) sum += i * i;
  return sum;
}
