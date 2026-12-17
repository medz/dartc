#include <stdint.h>
#include <string.h>

// Wide masks start at a byte boundary and need not be word aligned.
static inline void merge(uint8_t *p, uint64_t mask) {
  uint64_t word;
  memcpy(&word, p, sizeof(word));
  word |= mask;
  memcpy(p, &word, sizeof(word));
}

static inline void mark(uint64_t *a, int64_t i) {
  a[i >> 6] |= UINT64_C(1) << (i & 63);
}

int64_t sieve(uint8_t *bytes, int64_t n) {
  uint64_t *a = (uint64_t *)bytes;
  int64_t count = 0;
  for (int64_t i = 2; i <= n; ++i) {
    uint64_t hits = ~a[i >> 6] & (UINT64_MAX << (i & 63));
    while (!hits) {
      i = (i | 63) + 1;
      if (i > n) return count;
      hits = ~a[i >> 6];
    }
    i = (i & -64) + __builtin_ctzll(hits);
    if (i > n) return count;
#ifdef TRIANGLE
    if (i > 3037000499 || n < i * i) {
#else
    if (n < i + i) {
#endif
      int64_t w = i >> 6;
#ifdef PHASES
      extern void start_count(void);
      start_count();
#endif
      int64_t ones = __builtin_popcountll(a[w++] >> (i & 63));
      for (; w <= (n >> 6); ++w) ones += __builtin_popcountll(a[w]);
      return count + (n + 1 - i) - ones;
    }
    ++count;
#ifdef TRIANGLE
    int64_t j = i * i, step = i == 2 ? i : 2 * i;
#else
    int64_t j = i + i, step = i;
#endif
    if (step <= 56) {
      uint64_t pattern = 0;
      int delta = 0;
      for (; delta <= 56; delta += step) pattern |= UINT64_C(1) << delta;
      for (; j + 63 <= n; j += delta) {
        merge(bytes + (j >> 3), pattern << (j & 7));
      }
    }
    for (; j <= n - step; j += 2 * step) {
      mark(a, j);
      mark(a, j + step);
    }
    if (j <= n) mark(a, j);
  }
  return count;
}
