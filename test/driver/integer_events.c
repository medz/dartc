#include "integer_events.h"
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>

static int64_t inner(void) {
  if (completedEvents() != 0 || twice(5) != 10 || completedEvents() != 0)
    return -1;
  return 71;
}

int main(void) {
  int64_t result = drain(inner);
  int64_t finished = completedEvents();
  printf("nested=%" PRId64 " drained=%" PRId64 "\n", result, finished);
  return result != 71 || finished != 1;
}
