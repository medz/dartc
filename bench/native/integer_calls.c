// macOS C control for the five exports in test/driver/integer_calls.dart.
#include "integer_calls.h"
#include <pthread.h>

static pthread_mutex_t mutex = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
static uint64_t calls;

int64_t step(int64_t x, int64_t y) {
  int64_t sum = (int64_t)((uint64_t)x + (uint64_t)y);
  return sum < 0 ? y : sum;
}

int64_t guardedStep(int64_t x, int64_t y) { return step(x, y); }

int32_t narrowStep(int32_t x, int32_t y) { return (int32_t)step(x, y); }

int64_t observedStep(int64_t x, int64_t y) {
  pthread_mutex_lock(&mutex);
  ++calls;
  int64_t result = step(x, y);
  pthread_mutex_unlock(&mutex);
  return result;
}

int64_t invocationCount(void) {
  pthread_mutex_lock(&mutex);
  int64_t result = (int64_t)calls;
  pthread_mutex_unlock(&mutex);
  return result;
}
