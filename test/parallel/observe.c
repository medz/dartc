// Observe a generated program from outside its runtime. Each test caller
// has one joinable thread at a time, even when it runs several pairs.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#ifndef __APPLE__
#include <dlfcn.h>
#endif

struct sample {
  void *(*entry)(void *);
  void *argument;
  pthread_t caller;
  int64_t start, caller_cpu, worker_cpu;
};
static _Thread_local struct sample job;

static int64_t nanos(clockid_t clock) {
  struct timespec t;
  clock_gettime(clock, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void *run(void *argument) {
  struct sample *s = argument;
  if (pthread_equal(pthread_self(), s->caller)) abort();
  int64_t start = nanos(CLOCK_THREAD_CPUTIME_ID);
  void *result = s->entry(s->argument);
  s->worker_cpu = nanos(CLOCK_THREAD_CPUTIME_ID) - start;
  return result;
}

#ifdef __APPLE__
#define CREATE observe_create
#define JOIN observe_join
#define NEXT(name) name
#else
#define CREATE pthread_create
#define JOIN pthread_join
#define NEXT(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))
#endif

int CREATE(pthread_t *thread, const pthread_attr_t *attr,
           void *(*entry)(void *), void *arg) {
  if (getenv("FAIL_CREATE")) {
    fprintf(stderr, "create failed\n");
    return EAGAIN;
  }
  job.entry = entry;
  job.argument = arg;
  job.caller = pthread_self();
  job.start = nanos(CLOCK_MONOTONIC);
  int result = NEXT(pthread_create)(thread, attr, run, &job);
  job.caller_cpu = nanos(CLOCK_THREAD_CPUTIME_ID);
  return result;
}

int JOIN(pthread_t thread, void **result) {
  int64_t caller = nanos(CLOCK_THREAD_CPUTIME_ID) - job.caller_cpu;
  int status = NEXT(pthread_join)(thread, result);
  if (!status) {
    int64_t wall = nanos(CLOCK_MONOTONIC) - job.start;
    fprintf(stderr, "joined %lld %lld %lld\n", (long long)caller,
            (long long)job.worker_cpu, (long long)wall);
  }
  return status;
}

#ifdef __APPLE__
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hooks[] = {
  {CREATE, pthread_create}, {JOIN, pthread_join}
};
#endif
