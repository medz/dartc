#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef int64_t (*Local)(int64_t);
typedef void (*Listener)(int64_t *);
static pthread_t owner;

int64_t invoke(Local local, int64_t n) {
  owner = pthread_self();
  int64_t answer = local(n);
  return 100 * answer + local(-1);
}

int64_t consume(int64_t *p) {
  int64_t result = pthread_equal(owner, pthread_self()) ? *p : -1;
  free(p);
  return result;
}

static void *send(void *data) {
  Listener listener = *(Listener *)data;
  if (pthread_equal(owner, pthread_self())) abort();
  for (int n = 12; n <= 30; n += 18) {
    int64_t *p = malloc(sizeof *p);
    if (!p) abort();
    *p = n;
    listener(p);
  }
  return NULL;
}

void post(Listener listener) {
  owner = pthread_self();
  pthread_t t;
  if (pthread_create(&t, NULL, send, &listener) || pthread_join(t, NULL)) abort();
}

static void aborted(int signal) { _Exit(73); }

static void *wrong(void *data) {
  (*(Local *)data)(42);
  return NULL;
}

void wrong_thread(Local local) {
  pthread_t t;
  signal(SIGABRT, aborted);
  if (pthread_create(&t, NULL, wrong, &local) || pthread_join(t, NULL)) _Exit(74);
}

static int acquired, released;

static void summary(void) {
  if (acquired != released) abort();
  printf("released %d\n", released);
}

void *acquire(void) {
  if (!acquired && atexit(summary)) abort();
  ++acquired;
  return malloc(32);
}

void release(void *token) {
  free(token);
  ++released;
}

int64_t outstanding(void) { return acquired - released; }
