#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef COLLECT
#include "arena.h"
#endif

#ifdef WORKERS
#include <pthread.h>
extern int64_t mix(int64_t, int64_t);
typedef struct { int64_t n, result; } Job;
static void *worker(void *arg) {
  Job *job = arg;
  job->result = mix(job->n + 1, 53);
  return NULL;
}
__attribute__((noinline)) int64_t observe(int64_t i) { return i + 7; }
static int64_t run(int64_t n) {
  Job job = {n, 0};
  pthread_t thread;
  int started = HELPERS && !pthread_create(&thread, NULL, worker, &job);
  int64_t result = mix(n, 37);
  if (started) {
    if (pthread_join(thread, NULL)) abort();
  } else {
    worker(&job);
  }
  return result + job.result + observe(n);
}
#else
extern int64_t run(int64_t);
#endif
#if defined(STATE)
extern int64_t accrue(int64_t, int64_t);
static int64_t balance = 17;
int64_t step(int64_t i) {
  balance = accrue(balance, i);
  return balance;
}
#elif defined(COLLECT)
extern int64_t read_value(Obj *);
Obj *push(Obj *previous, int64_t i) {
  int64_t value = i + read_value(previous);
  Obj *node = make(NODE, previous);
  node->value = value;
  node->tail->next = previous;
  return node;
}
#endif

int main(int argc, char **argv) {
#ifdef COLLECT
  setup();
#endif
#ifdef HOT
  puts("1");
  fflush(stdout);
#endif
  int64_t result = run(LENGTH + argc - 1);
  printf("%" PRId64 "\n", result);
#ifdef HOT
  fflush(stdout);
#endif
#ifdef STATE
  printf("%" PRId64 "\n", balance);
#endif
  return 0;
}
