#include "reentry.h"
#include <inttypes.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

static int32_t enter(int32_t n) { return -inner(n); }
static int32_t again(int32_t n) { return -outer(enter, n + 1); }
static int32_t leave(int32_t n) { exit(0); }

// On Darwin the image's release handler runs first. The C call which
// started exit still has a live outer frame and owns the recursive lock.
static void at_exit(void) {
  printf("%" PRId64 "\n", inner(100));
}

static void *exercise(void *arg) {
  // Both live lists span the C call to inner. The two sums in the
  // innermost outer cancel except for their length.
  for (int64_t i = 1; i <= 32; ++i) {
    if (outer(again, i) != i * (i + 1) / 2 - (i + 1)) abort();
  }
  return NULL;
}

int main(void) {
  pthread_t thread;
  if (atexit(at_exit) || pthread_create(&thread, NULL, exercise, NULL)) return 1;
  exercise(NULL);
  if (pthread_join(thread, NULL)) return 1;
  printf("%" PRId64 "\n", outer(enter, 33));
  outer(leave, 17);
  return 2;
}
