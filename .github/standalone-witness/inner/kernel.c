#include <stddef.h>
#include <stdint.h>

#if FILL
void *transfer(void *block, int value, size_t n) {
  unsigned char *out = block;
  for (size_t i = 0; i < n; ++i) out[i] = (unsigned char)value;
  return block;
}
#else
void *transfer(void *restrict block, const void *restrict read, size_t n) {
  unsigned char *out = block;
  const unsigned char *in = read;
  for (size_t i = 0; i < n; ++i) out[i] = in[i];
  return block;
}
#endif
