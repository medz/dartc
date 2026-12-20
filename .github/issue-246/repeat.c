#include "hot.h"
#include <errno.h>

extern int64_t runSum(int64_t seed);

static int64_t number(char *arg) {
  char *end;
  errno = 0;
  int64_t value = strtoll(arg, &end, 10);
  if (errno || end == arg || *end) exit(1);
  return value;
}

int main(int argc, char **argv) {
  if (argc != 3) return 1;
  int64_t value = number(argv[1]), count = number(argv[2]);
  write_integer(1);
  for (int64_t i = 0; i < count; ++i) value = runSum(value);
  write_integer(value);
  return 0;
}
