#include "leaf.h"

// Compile with -fwrapv. The signed comparison follows the addition.
int64_t combine(int64_t x, int64_t y) {
#if defined(RECORD)
  const struct { int64_t first, second; } pair = {x, y};
  return pair.first + pair.second;
#elif defined(SELECT)
  int64_t z = x + y;
  return z < 0 ? y : z;
#else
  return x + y;
#endif
}
