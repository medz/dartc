// All three programs submit each measured integer line in one write.
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void write_integer(int64_t n) {
  char bytes[32];
  int size = snprintf(bytes, sizeof bytes, "%" PRId64 "\n", n);
  if (size <= 0 || write(STDOUT_FILENO, bytes, size) != size) exit(1);
}
