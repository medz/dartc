#include "integer_admission.h"
#include <errno.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int inside, attempt, released, finished;
static int64_t nested, outer, other;

static int64_t callback(int64_t value) {
  nested = addTotal(value);
  if (independent(-8) != 0) return -50;
  pthread_mutex_lock(&gate);
  inside = 1;
  pthread_cond_broadcast(&changed);
  while (!released) pthread_cond_wait(&changed, &gate);
  pthread_mutex_unlock(&gate);
  return nested;
}

static void *hold(void *unused) {
  (void)unused;
  outer = enterHost(callback);
  return NULL;
}

static void *probe(void *unused) {
  (void)unused;
  pthread_mutex_lock(&gate);
  while (!inside) pthread_cond_wait(&changed, &gate);
  attempt = 1;
  pthread_cond_broadcast(&changed);
  pthread_mutex_unlock(&gate);
  other = independent(34);
  pthread_mutex_lock(&gate);
  finished = 1;
  pthread_cond_broadcast(&changed);
  pthread_mutex_unlock(&gate);
  return NULL;
}

int main(void) {
  pthread_t holder, observer;
  if (pthread_create(&holder, NULL, hold, NULL) ||
      pthread_create(&observer, NULL, probe, NULL)) return 2;
  pthread_mutex_lock(&gate);
  while (!attempt) pthread_cond_wait(&changed, &gate);
  struct timespec deadline;
  clock_gettime(CLOCK_REALTIME, &deadline);
  deadline.tv_nsec += 200000000;
  if (deadline.tv_nsec >= 1000000000) {
    ++deadline.tv_sec;
    deadline.tv_nsec -= 1000000000;
  }
  int status = 0;
  while (!finished && status == 0)
    status = pthread_cond_timedwait(&changed, &gate, &deadline);
  int early = finished;
  released = 1;
  pthread_cond_broadcast(&changed);
  pthread_mutex_unlock(&gate);
  pthread_join(holder, NULL);
  pthread_join(observer, NULL);
  printf("nested=%" PRId64 " outer=%" PRId64 " other=%" PRId64 " early=%d\n",
         nested, outer, other, early);
  return status != ETIMEDOUT || early || nested != 7 || outer != 14 || other != 42;
}
