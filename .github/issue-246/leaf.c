#include "leaf.h"
#include "hot.h"
#include <limits.h>

// The call is in another translation unit. No link-time optimization.
// In both loops every result contributes to the observable final value.
int main(int argc, char **argv) {
  if (argc != 5) return 64;
  int64_t x = strtoll(argv[1], NULL, 10);
  int64_t y = strtoll(argv[2], NULL, 10);
  int64_t count = strtoll(argv[3], NULL, 10);
  int batch = atoi(argv[4]);
  if (count < 0 || count > 1000000000 || (batch != 0 && batch != 1)) return 64;
  write_integer(1);
  if (batch) {
    int64_t totals[4] = {0};
    for (int64_t i = 0; i < count; ++i) {
      totals[i & 3] += combine(x + i, y);
    }
    x = (totals[0] + totals[1]) + (totals[2] + totals[3]);
  } else {
    for (int64_t i = 0; i < count; ++i) x = combine(x, y);
  }
  write_integer(x);
  return 0;
}
