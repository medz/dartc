#include <stdint.h>
#include <stddef.h>
#include <string.h>

// Save each complete group before the first overlapping store in it.
// Clang can use unaligned vector moves for both copies of a fixed extent.
void *move_bytes(void *dst, const void *src, size_t n) {
  unsigned char *d = dst;
  const unsigned char *s = src;
  unsigned char block[64];
  if ((uintptr_t)d - (uintptr_t)s < n) {
    while (n >= sizeof block) {
      n -= sizeof block;
      memcpy(block, s + n, sizeof block);
      memcpy(d + n, block, sizeof block);
    }
    while (n) { --n; d[n] = s[n]; }
  } else {
    while (n >= sizeof block) {
      memcpy(block, s, sizeof block);
      memcpy(d, block, sizeof block);
      d += sizeof block;
      s += sizeof block;
      n -= sizeof block;
    }
    for (size_t i = 0; i < n; ++i) d[i] = s[i];
  }
  return dst;
}
