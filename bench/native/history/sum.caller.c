#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#ifndef COUNT
#define COUNT 4000000
#endif
#ifdef FIXED_FACTOR
int64_t runSum(int64_t);
#else
int64_t runSum(int64_t, int64_t);
#endif
int main(int argc, char **argv) {
  for (int i = 0; i < REPEATS; ++i) {
    if (argc != 2) return 1;
    char *end;
    errno = 0;
    int64_t seed = strtoll(argv[1], &end, 10);
    if (errno || end == argv[1] || *end) return 1;
#ifdef FIXED_FACTOR
    printf("%" PRId64 "\n", runSum(seed));
#else
    printf("%" PRId64 "\n", runSum(seed, COUNT));
#endif
  }
}
