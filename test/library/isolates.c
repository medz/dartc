#include "isolates.h"
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>

static atomic_int ready;

static void *landing(void *result) {
  ready++;
  while (ready < 2) {}
  *(int64_t *)result = first_call();
  return NULL;
}

int main(void) {
  // Every host thread enters the same root isolate, one at a time.
  pthread_t threads[2];
  int64_t values[2] = {0};
  for (int i = 0; i < 2; i++) {
    if (pthread_create(&threads[i], NULL, landing, &values[i])) return 1;
  }
  for (int i = 0; i < 2; i++) {
    if (pthread_join(threads[i], NULL)) return 1;
  }
  int first = values[0] < values[1] ? 0 : 1;
  printf("threads: %" PRId64 " %" PRId64 "\n", values[first], values[1 - first]);
  uint8_t input[3] = {'a', 'B', '!'};
  for (int call = 0; call < 2; call++) {
    uint8_t upper[3] = {0xff, 0xff, 0xff};
    int64_t extra[5] = {-1, -1, -1, -1, -1};
    isolate_batch(input, 3, upper, extra);
    printf("batch: %u %u %u | %" PRId64 " %" PRId64 " %" PRId64 " %" PRId64
           " %" PRId64 "\n",
           (unsigned)upper[0], (unsigned)upper[1], (unsigned)upper[2],
           extra[0], extra[1], extra[2], extra[3], extra[4]);
  }
  for (int call = 0; call < 2; call++) {
    int64_t value = 0;
    spawn_probe(&value);
    printf("spawn: %" PRId64 "\n", value);
  }
  int64_t value = 0;
  run_error(&value, 0);
  printf("run ok: %" PRId64 "\n", value);
  run_error(&value, 1);
  printf("run error: %" PRId64 "\n", value);
  parallel_probe(&value);
  printf("parallel: %" PRId64 "\n", value);

  int64_t (*step)(int64_t) = make_step();
  printf("callback: %" PRId64 "\n", step(5));
  close_step();
  worker_callback(&value);
  printf("worker callback: %" PRId64 "\n", value);
  kill_busy(&value);
  printf("killed: %" PRId64 "\n", value);
  lifecycle(&value);
  printf("exit: %" PRId64 "\n", value);
  end_root();
  if (first_call() != 0) return 1;
  return 0;
}
