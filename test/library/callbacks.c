#include "callbacks.h"
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

enum { THREADS = 4, TIMES = 2000 };

static int64_t (*adder)(int64_t);
static void (*notice)(int64_t);
static atomic_int inside;

static void run(void *(*body)(void *)) {
  pthread_t threads[THREADS];
  for (int i = 0; i < THREADS; i++) {
    if (pthread_create(&threads[i], NULL, body, NULL)) abort();
  }
  for (int i = 0; i < THREADS; i++) pthread_join(threads[i], NULL);
}

static void *takeTurns(void *unused) {
  for (int i = 0; i < TIMES; i++) {
    adder(1);
    add(1);
  }
  return NULL;
}

/// All are here at once, since each waits for the others.
static void *send(void *unused) {
  inside++;
  while (inside < THREADS) {}
  for (int i = 1; i <= TIMES; i++) notice(i);
  return NULL;
}

static void start(void (*listener)(int64_t)) {
  notice = listener;
  run(send);
}

int main(void) {
  int32_t numbers[] = {3, 8, 1, 6, 5, 2};
  printf("%" PRId64 ":", arrange(numbers, 6));
  for (int i = 0; i < 6; i++) printf(" %d", numbers[i]);
  puts("");
  adder = openAdder(10);
  printf("%" PRId64, adder(2));
  printf(" %" PRId64 "\n", adder(-1));
  // What the callback schedules runs before C goes on.
  printf("%" PRId64, adder(1001));
  printf(" %" PRId64 "\n", add(0));
  printf("%" PRId64, through(adder, 2000));
  printf(" %" PRId64 "\n", add(0));
  run(takeTurns);
  printf("%" PRId64 "\n", add(0));
  closeAdder();
  int64_t sum = 0;
  gather(start, THREADS * TIMES, &sum);
  printf("%" PRId64 "\n", sum);
  return 0;
}
