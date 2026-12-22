#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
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

static Listener notice;
static pthread_t producer;

static void offer(int64_t value) {
  int64_t *p = malloc(sizeof *p);
  if (!p) abort();
  *p = value;
  notice(p);
}

static void *send(void *data) {
  if (pthread_equal(owner, pthread_self())) abort();
  offer(12);
  offer(29);
  return NULL;
}

void post(Listener listener) {
  owner = pthread_self();
  notice = listener;
  offer(1);
}

/// Any number of threads can be here at once.
void tell(Listener listener) { listener(NULL); }

typedef void (*Notice)(int64_t);
struct series { Notice send; int step; };

void sequence(Notice start, Notice first, Notice second) {
  start(1);
  for (int i = 1; i <= 31; ++i) {
    first(i);
    second(i);
  }
}

static void *publish(void *input) {
  struct series *s = input;
  for (int i = 1; i <= 4096; ++i) s->send(s->step * i);
  return NULL;
}

void batch(Notice send) {
  pthread_t a, b;
  struct series up = {send, 1}, down = {send, -1};
  if (pthread_create(&a, NULL, publish, &up) ||
      pthread_create(&b, NULL, publish, &down) ||
      pthread_join(a, NULL) || pthread_join(b, NULL)) abort();
  send(0);
  send(4097);
}

int64_t consume(int64_t *p) {
  if (!pthread_equal(owner, pthread_self())) abort();
  int64_t result = *p;
  free(p);
  // The first delivery starts the producer after main returns. By the
  // second delivery, join before close so no later invocation is possible.
  if (result == 1 && pthread_create(&producer, NULL, send, NULL)) abort();
  if (result == 12 && pthread_join(producer, NULL)) abort();
  return result;
}

// A process-wide signal could reach the caller instead of the thread
// rejected by the callback. Touch the thread-local flag before delivery.
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "signal-safe access");
static _Thread_local _Atomic int rejected;
static void aborted(int signal) { _Exit(rejected ? 73 : 76); }

static void *wrong(void *data) {
  if (getenv("BLOCK_SIGABRT")) {
    sigset_t mask;
    if (sigemptyset(&mask) || sigaddset(&mask, SIGABRT) ||
        pthread_sigmask(SIG_BLOCK, &mask, NULL)) _Exit(75);
  }
  rejected = 1;
  (*(Local *)data)(42);
  return NULL;
}

void wrong_thread(Local local) {
  pthread_t t;
  rejected = 0;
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

struct reading { double value; float weight; int8_t kind; };
struct wide { int64_t parts[5]; };

double fold(double (*step)(double, float), int n) {
  double total = 0;
  for (int i = 0; i < n; ++i) total = step(total, i);
  return total;
}

int count(_Bool (*test)(uint8_t), int from, int to) {
  int n = 0;
  for (int i = from; i < to; ++i) n += test((uint8_t)i);
  return n;
}

struct reading adjust(struct reading (*change)(struct reading, int16_t)) {
  return change((struct reading){1.5, 0.25f, -3}, -2);
}

int64_t total(struct wide (*make)(struct wide)) {
  struct wide w = make((struct wide){{1, 2, 3, 4, 5}});
  int64_t n = 0;
  for (int i = 0; i < 5; ++i) n += w.parts[i];
  return n;
}

typedef void (*Report)(struct reading, _Bool, struct wide, float);

static void *report(void *data) {
  for (int i = 0; i < 3000; ++i) {
    ((Report)data)((struct reading){i, 0.5f, (int8_t)i}, i % 3 == 0,
                   (struct wide){{i, 2 * i, 3 * i, 4 * i, 5 * i}}, 1.25f);
  }
  return NULL;
}

void reports(Report send) {
  pthread_t t;
  if (pthread_create(&t, NULL, report, (void *)send) || pthread_join(t, NULL)) abort();
}
