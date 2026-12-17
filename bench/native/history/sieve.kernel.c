#include <stdint.h>
#include <string.h>

#ifdef MASKS
static inline int64_t mark(uint8_t *a, int64_t j, int64_t n,
                           int step, uint64_t lo, uint64_t hi) {
  for (; j + 15 <= n; j += step) {
    uint64_t pair[2];
    memcpy(pair, a + j, 16);
    pair[0] |= lo;
    pair[1] |= hi;
    memcpy(a + j, pair, 16);
  }
  return j;
}
#endif

int64_t sieve(uint8_t *a, int64_t n) {
  int64_t count = 0;
  for (int64_t i = 2; i <= n; i++) {
    // Only 0 and 1 occur. Scan within the initialized portion.
    while (i + 7 <= n) {
      uint64_t word;
      memcpy(&word, a + i, sizeof word);
      uint64_t hits = ~word & UINT64_C(0x0101010101010101);
      if (hits) {
        i += __builtin_ctzll(hits) >> 3;
        goto prime;
      }
      i += 8;
    }
    while (i <= n && a[i]) i++;
    if (i > n) break;
  prime:
#ifdef PAIRS
    if (n < i + i) {
      int64_t ones = 0;
      for (int64_t j = i; j + 7 <= n; j += 8) {
        uint64_t word;
        memcpy(&word, a + j, sizeof word);
        ones += (word * UINT64_C(0x0101010101010101)) >> 56;
      }
      for (int64_t j = i + ((n + 1 - i) & -8); j <= n; j++) ones += a[j];
      return count + (n + 1 - i) - ones;
    }
    count++;
    int64_t j = i + i;
#ifdef MASKS
    if (i <= 4) {
      const uint64_t even = UINT64_C(0x0001000100010001);
      const uint64_t third = UINT64_C(0x0001000001000001);
      const uint64_t fourth = UINT64_C(0x0000000100000001);
      if (i == 2) j = mark(a, j, n, 16, even, even);
      if (i == 3) j = mark(a, j, n, 18, third, third << 8);
      if (i == 4) j = mark(a, j, n, 16, fourth, fourth);
    }
#endif
    for (; j <= n - i; j += 2 * i) {
      a[j] = 1;
      a[j + i] = 1;
    }
    if (j <= n) a[j] = 1;
#else
    count++;
    for (int64_t j = i + i; j <= n; j += i) a[j] = 1;
#endif
  }
  return count;
}
