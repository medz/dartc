#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef int64_t (*Local)(int64_t);
typedef void (*Listener)(int64_t);
static int acquired, released;
static pthread_t owner;

static void summary(void) {
  if (acquired != released) abort();
  puts("balanced");
}

void *acquire(void) {
  if (!acquired) {
    owner = pthread_self();
    if (atexit(summary)) abort();
  }
  ++acquired;
  return malloc(32);
}

void release(void *token) {
  free(token);
  ++released;
}

int64_t outstanding(void) {
  return acquired - released;
}

int64_t invoke(Local local, int64_t argument) {
  if (!pthread_equal(owner, pthread_self())) abort();
  int64_t result = local(argument);
  return result * 100 + local(-1);
}

static void *send(void *data) {
  if (pthread_equal(owner, pthread_self())) abort();
  (*(Listener *)data)(18);
  return NULL;
}

void post(Listener listener) {
  pthread_t thread;
  if (pthread_create(&thread, NULL, send, &listener) ||
      pthread_join(thread, NULL)) abort();
}
