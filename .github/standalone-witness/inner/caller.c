#include "hot.h"
#include <errno.h>
#include <limits.h>
#include <string.h>

#if FILL
extern void *transfer(void *, int, size_t);
#else
extern void *transfer(void *, const void *, size_t);
#endif

static size_t number(const char *s, size_t maximum) {
  char *end;
  errno = 0;
  unsigned long n = strtoul(s, &end, 10);
  if (errno || end == s || *end || n > maximum) exit(64);
  return n;
}

// Identical allocation, lifetime, entry ABI, checks and writes in each arm.
// Write one nonconstant source byte each time to keep the copies observable.
int main(int argc, char **argv) {
  if (argc != 4) return 64;
  size_t n = number(argv[1], 1UL << 24);
  size_t times = number(argv[2], 1UL << 26);
  size_t offset = number(argv[3], 15);
  if (!times) return 64;
  const size_t pad = 32 + offset;
  unsigned char *base = malloc(n + 96);
  if (!base) abort();
  memset(base, 0x5a, n + 96);
  unsigned char *dst = base + pad;
#if !FILL
  unsigned char *input = malloc(n + 96);
  if (!input) abort();
  unsigned char *src = input + 32 + 2*offset;
  for (size_t i = 0; i < n; ++i) src[i] = (unsigned char)(13 + 103*i);
#endif
  uint64_t result = 0;
  write_integer(1);
  for (size_t round = 0; round < times; ++round) {
#if FILL
    int value = offset ? (int)round - 257 : 0;
    if (transfer(dst, value, n) != dst) abort();
#else
    if (n) src[n-1] = (unsigned char)round;
    if (transfer(dst, src, n) != dst) abort();
#endif
    if (n) result += dst[n-1];
  }
  write_integer((int64_t)result);
  for (size_t i = 0; i < n + 96; ++i) {
    unsigned char expected = 0x5a;
    if (i >= pad && i < pad + n) {
#if FILL
      expected = offset ? (unsigned char)(times - 1 - 257) : 0;
#else
      size_t index = i - pad;
      expected = (unsigned char)(index == n-1 ? times-1 : 13 + 103*index);
      if (src[index] != expected) abort();
#endif
    }
    if (base[i] != expected) abort();
  }
#if !FILL
  free(input);
#endif
  free(base);
  return 0;
}
