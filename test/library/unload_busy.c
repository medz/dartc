#include <dlfcn.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

// Unloads the library while its workers run and threads that called it live.

#define CHECK(condition)                                                       \
  if (!(condition)) {                                                          \
    printf("line %d: %s\n", __LINE__, #condition);                             \
    exit(1);                                                                   \
  }

static atomic_int ended, turns, works, called, ends;
static int64_t (*next)(void);
static void (*hold)(void (*)(void *), void *);
static void (*work)(int64_t (*)(int64_t));

static void end(void *token) { *(atomic_int *)token += 1; }

static int64_t turn(int64_t calls) {
  turns++;
  sched_yield();
  return works;
}

static void *stay(void *_) {
  next();
  hold(end, &ended);
  called = 1;
  while (!ends) sched_yield();
  return NULL;
}

static void *load(const char *path) {
  void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  CHECK(library != NULL);
  next = (int64_t(*)(void))dlsym(library, "next");
  hold = (void (*)(void (*)(void *), void *))dlsym(library, "hold");
  work = (void (*)(int64_t(*)(int64_t)))dlsym(library, "work");
  CHECK(next != NULL && hold != NULL && work != NULL);
  CHECK(next() == 1);
  hold(end, &ended);
  return library;
}

static void wait_for(atomic_int *value, int least) {
  while (*value < least) sched_yield();
}

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  for (int round = 0; round < 10; round++) {
    // A thread that has called it outlives it.
    pthread_t thread;
    void *library = load(argv[1]);
    ended = called = ends = 0;
    CHECK(!pthread_create(&thread, NULL, stay, NULL));
    wait_for(&called, 1);
    CHECK(!dlclose(library));
    CHECK(ended == 2);
    ends = 1;
    CHECK(!pthread_join(thread, NULL));
    CHECK(ended == 2);

    // A worker keeps it until it ends.
    ended = turns = 0;
    works = 1;
    library = load(argv[1]);
    work(turn);
    work(turn);
    wait_for(&turns, 1);
    CHECK(!dlclose(library));
    int before = turns;
    wait_for(&turns, before + 4);
    CHECK(ended == 0);
    works = 0;
    wait_for(&ended, 1);

    // One that has hardly begun does so too.
    ended = 0;
    library = load(argv[1]);
    work(turn);
    CHECK(!dlclose(library));
    wait_for(&ended, 1);
  }
  puts("fine");
  return 0;
}
