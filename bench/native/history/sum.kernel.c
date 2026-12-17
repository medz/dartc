#include <stdint.h>
static int64_t combine(int64_t a, int64_t b) {
#ifdef RECORD
  struct {int64_t x, y;} pair = {a,b};
  return pair.x + pair.y;
#else
  return a + b;
#endif
}
#ifdef FIXED_FACTOR
int64_t runSum(int64_t value) {
  uint32_t scaled = (uint32_t)value * FIXED_FACTOR;
  return combine(scaled, FIXED_BIAS) & 0x7fffffff;
}
#else
int64_t runSum(int64_t value, int64_t n) {
  for (int64_t i = 0; i < n; ++i)
    value = combine((value * 31) & 0x7fffffff, i) & 0x7fffffff;
  return value;
}
#endif
