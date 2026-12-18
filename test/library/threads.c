#include "pairs.h"
#include <inttypes.h>
#include <pthread.h>
#include <stdio.h>

// Several threads enter the same library at once. Each call allocates
// objects that only that call can reach.
static void *work(void *result) {
  int64_t total = 0;
  for (int i = 0; i < 100000; i++) {
    total += pair_sum(i);
  }
  *(int64_t *)result = total;
  return NULL;
}

int main(void) {
  pthread_t threads[4];
  int64_t totals[4];
  for (int i = 0; i < 4; i++) {
    if (pthread_create(&threads[i], NULL, work, &totals[i]) != 0) return 1;
  }
  int64_t total = 0;
  for (int i = 0; i < 4; i++) {
    pthread_join(threads[i], NULL);
    total += totals[i];
  }
  printf("%" PRId64 "\n", total);
  return 0;
}
