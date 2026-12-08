#include "integer_bindings.h"
#include <assert.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>

static atomic_int ready;

static void *increment(void *unused) {
  atomic_fetch_add(&ready, 1);
  while (atomic_load(&ready) < 4) {}
  for (int i = 0; i < 2000; ++i) addToSum(1);
  return NULL;
}

int main(void) {
  assert(sample(0) == 0);
  assert(replaceSkipped(INT64_MIN) == INT64_MIN);
  assert(sample(2) == INT64_MIN && sample(0) == 0);
  assert(sample(1) == 22 && sample(1) == 22 && sample(0) == 2);
  assert(sample(3) == 75 && sample(4) == 2 && sample(3) == 75);
  assert(addToSum(10) == 10 && sample(7) == 17 && addToSum(-17) == 0);
  pthread_t threads[4];
  for (int i = 0; i < 4; ++i)
    assert(pthread_create(&threads[i], NULL, increment, NULL) == 0);
  for (int i = 0; i < 4; ++i) assert(pthread_join(threads[i], NULL) == 0);
  printf("runs=%" PRId64 " nested=%" PRId64 " visits=%" PRId64
         " sum=%" PRId64 "\n", (int64_t)sample(0), (int64_t)sample(3),
         (int64_t)sample(4), (int64_t)addToSum(0));
  return 0;
}
