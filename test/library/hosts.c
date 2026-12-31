#include "hosts.h"
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

// Compiled with OWN if each thread of the host has an isolate of its own.
#ifndef OWN
#define OWN 0
#endif
#define THREADS 8

#define CHECK(condition)                                                       \
  if (!(condition)) {                                                          \
    printf("line %d: %s\n", __LINE__, #condition);                             \
    exit(1);                                                                   \
  }

typedef int64_t Function(int64_t);
static atomic_int inside, ended, turns, works, repeated;
static atomic_llong entered;
static Function *local;

static void run(int count, void *(*body)(void *)) {
  pthread_t threads[THREADS];
  for (int i = 0; i < count; i++)
    CHECK(!pthread_create(&threads[i], NULL, body, NULL));
  for (int i = 0; i < count; i++) CHECK(!pthread_join(threads[i], NULL));
}

// Returns once all threads are in here.
static int64_t meet(int64_t value) {
  inside++;
  while (inside < THREADS) sched_yield();
  return value;
}

static void end(void *token) { *(atomic_int *)token += 1; }

static void *count(void *_) {
  CHECK(next() == 1 && next() == 2);
  CHECK(through(meet, 7) == 7);
  CHECK(next() == 3);
  hold(end, &ended);
  return NULL;
}

static void *once(void *_) {
  int64_t value = next();
  CHECK(!OWN || value == 1);
  return NULL;
}

static void *gone(void *_) {
  CHECK(next() == 1);
  leave();
  CHECK(next() == 0);
  return NULL;
}

// The worker calls the library again through this, and gets its own variables.
static int64_t turn(int64_t calls) {
  int64_t value = next();
  if (value != calls + 1) repeated++;
  turns++;
  sched_yield();
  return works;
}

static int64_t again(int64_t value) {
  entered++;
  return next() * 10 + value;
}

static void *call_local(void *_) {
  local(1);
  return NULL;
}

static void *make_local(void *_) {
  next();
  local = callback();
  return NULL;
}

// Has one of its own, but calls that of the thread that ended.
static void *call_late(void *_) {
  Function *late = local;
  make_local(NULL);
  late(1);
  return NULL;
}

static void *call_long(void *_) {
  while (1) {
    next();
    through(again, 1);
  }
  return NULL;
}

// The address space of the process in pages, or zero where nothing tells.
static long pages(void) {
  long count = 0;
#ifdef __linux__
  FILE *file = fopen("/proc/self/statm", "r");
  CHECK(file != NULL && fscanf(file, "%ld", &count) == 1);
  fclose(file);
#endif
  return count;
}

int main(int argc, char **argv) {
#ifdef __linux__
  // Writing down a process with such a large address space takes a minute.
  if (argc % 2 == 0) prctl(PR_SET_DUMPABLE, 0);
#endif
  if (argc == 2) {
    // A thread that is not in the isolate cannot call what belongs to it.
    next();
    local = callback();
    CHECK(local(1) == 2);
    run(1, call_local);
    return 0;
  }
  if (argc == 3) {
    // The process ends while others call.
    pthread_t threads[4];
    for (int i = 0; i < 4; i++) pthread_create(&threads[i], NULL, call_long, 0);
    while (entered < 100) sched_yield();
    exit(7);
  }
  if (argc == 4) {
    run(1, make_local);
    run(1, call_late);
    return 0;
  }
  if (OWN) {
    run(THREADS, count);
    CHECK(ended == THREADS);
    run(1, gone);
  }
  run(THREADS, once);
  long space = pages();
  for (int i = 1; i < 100; i++) run(THREADS, once);
  // What ends leaves less than the heap of one, which has 2 << 30 pages.
  CHECK(pages() - space < 1 << 20);
  int64_t before = next();
  CHECK(before == (OWN ? 1 : THREADS * 100 + 1));
  CHECK(through(again, 3) == (before + 1) * 10 + 3);

  // One that goes on does not keep the call that starts it.
  works = 1;
  work(turn);
  while (turns < 3) sched_yield();
  CHECK(next() == before + 2);
  heard();
  CHECK(heard() == 1);
  works = 0;
  int64_t answer = 0;
  ask(&answer);
  CHECK(answer == 10 + before + 2);
  CHECK(repeated == 0);

  local = callback();
  CHECK(local(1) == before + 3);
  puts("fine");
  return 0;
}
