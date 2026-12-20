#include "hot.h"
#include <pthread.h>

// One independent sum per participant in the two-grain case. Keep the
// worker until all repeated submissions have completed.
extern uint64_t squares(uint64_t n);
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
enum phase { idle, running, finished };
static enum phase state;
static uint64_t argument, answer;

static void *serve(void *unused) {
  (void)unused;
  pthread_mutex_lock(&mutex);
  for (;;) {
    while (state == idle) pthread_cond_wait(&ready, &mutex);
    if (state == finished) break;
    uint64_t value = argument;
    pthread_mutex_unlock(&mutex);
    uint64_t result = squares(value);
    pthread_mutex_lock(&mutex);
    answer = result;
    state = idle;
    pthread_cond_signal(&ready);
  }
  pthread_mutex_unlock(&mutex);
  return NULL;
}

int main(int argc, char **argv) {
  (void)argv;
  // Inputs deliberately bracket the historical crossover. The bounds
  // imply at most two full 250k grains across the pair.
  if (argc < 4 || argc > 15) return 64;
  uint64_t n = (argc - 3) * 25000;
#ifdef HOT
  write_integer(1);
#endif
  uint64_t total = 0;
  pthread_t worker;
  int active = HELPER && n >= 250000 && pthread_create(&worker, NULL, serve, NULL) == 0;
  for (int i = 0; i < TIMES; ++i) {
    if (!active) {
      total += squares(n) + squares(n + 1);
      continue;
    }
    pthread_mutex_lock(&mutex);
    argument = n + 1;
    state = running;
    pthread_cond_signal(&ready);
    pthread_mutex_unlock(&mutex);
    uint64_t first = squares(n);
    pthread_mutex_lock(&mutex);
    while (state != idle) pthread_cond_wait(&ready, &mutex);
    total += first + answer;
    pthread_mutex_unlock(&mutex);
  }
  if (active) {
    pthread_mutex_lock(&mutex);
    state = finished;
    pthread_cond_signal(&ready);
    pthread_mutex_unlock(&mutex);
    if (pthread_join(worker, NULL)) return 1;
  }
  write_integer((int64_t)total);
  return 0;
}
