#include "steps.h"
#include "hot.h"
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 2) return 1;
  int64_t x = INT64_MAX - 7;
  const int64_t n = 4000003;
  write_integer(1);
  if (!strcmp(argv[1], "direct")) {
    for (int64_t i = 0; i < n; i++) x = direct_sum(x, 3);
  } else if (!strcmp(argv[1], "record")) {
    for (int64_t i = 0; i < n; i++) x = record_sum(x, 3);
  } else if (!strcmp(argv[1], "step")) {
    for (int64_t i = 0; i < n; i++) x = step(x, 3);
  } else if (!strcmp(argv[1], "called")) {
    for (int64_t i = 0; i < n; i++) x = call_step(x, 3);
  } else if (!strcmp(argv[1], "narrow")) {
    int32_t small = INT32_MAX - 7;
    for (int64_t i = 0; i < n; i++) small = narrow_step(small, 3);
    x = small;
  } else if (!strcmp(argv[1], "lists")) {
    x = 0;
    for (int r = 0; r < 8; r++) {
      for (int i = 0; i < 2000; i++) x += list_sum(i);
      x += list_sums(100);
    }
  } else {
    return 1;
  }
  write_integer(x);
  return 0;
}
