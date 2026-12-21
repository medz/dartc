#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

#define DECLARE(shape) \
    extern uint64_t shape##_high(uint64_t, uint64_t); \
    extern uint64_t shape##_low(uint64_t, uint64_t)
DECLARE(guard);
DECLARE(other);
DECLARE(zero);
DECLARE(plain);
DECLARE(join);

typedef uint64_t (*op)(uint64_t, uint64_t);
static uint64_t check(uint64_t x, uint64_t selector) {
  const op high[] = {guard_high, other_high, zero_high, plain_high, join_high};
  const op low[] = {guard_low, other_low, zero_low, plain_low, join_low};
  const int scan[] = {x != 0, selector != 0, !x, 1, x || selector};
  unsigned left = 0, right = 0;
  while (left < 64 && !(x & (UINT64_C(1) << (63 - left)))) left++;
  while (right < 64 && !(x & (UINT64_C(1) << right))) right++;
  for (int i = 0; i < 5; ++i) {
    if (low[i](x, selector) != (scan[i] ? right : 73) ||
        high[i](x, selector) != (scan[i] ? left : 73)) {
      fprintf(stderr, "wrong at %d x=%" PRIx64 " selector=%" PRIx64 "\n", i, x, selector);
      exit(1);
    }
  }
  return 10;
}

int main(void) {
  uint64_t calls = 0;
  for (int s = 0; s < 2; ++s) {
    const uint64_t selector = (uint64_t)s << 63;
    calls += check(0, selector);
    calls += check(UINT64_MAX, selector);
    for (unsigned i = 0; i < 64; ++i) {
      const uint64_t bit = UINT64_C(1) << i;
      calls += check(bit, selector);
      calls += check(~bit, selector);
    }
  }
  printf("%" PRIu64 "\n", calls);
  return 0;
}
