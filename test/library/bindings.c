#include "bindings.h"
#include <inttypes.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>

// A correct final balance alone would not detect a caller that observes
// another deposit's result. Every intermediate balance must occur once.
enum { threads = 4, count = 4096 };
static int64_t returned[threads][count];
static atomic_int ready;

static void *add(void *output) {
  int64_t *row = output;
  atomic_fetch_add(&ready, 1);
  while (atomic_load(&ready) != threads) sched_yield();
  for (int i = 0; i < count; ++i) row[i] = deposit(1);
  return NULL;
}

int main(void) {
  int64_t first = deposit(1);
  int64_t start = deposit(4);
  printf("%" PRId64 " %" PRId64 "\n", first, start);
  if (start != 15) return 1;
  pthread_t workers[threads];
  for (int t = 0; t < threads; ++t) {
    if (pthread_create(&workers[t], NULL, add, returned[t])) return 1;
  }
  unsigned char seen[threads * count] = {0};
  for (int t = 0; t < threads; ++t) {
    if (pthread_join(workers[t], NULL)) return 1;
    int64_t previous = start;
    for (int i = 0; i < count; ++i) {
      int64_t balance = returned[t][i];
      if (balance <= previous || balance > start + threads * count) return 1;
      if (seen[balance - start - 1]++) return 1;
      previous = balance;
    }
  }
  return deposit(0) != start + threads * count;
}
