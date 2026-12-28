#include <string.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#ifdef _WIN32
#include <malloc.h>
#define aligned_alloc(alignment, size) _aligned_malloc(size, alignment)
#endif

void *aligned(size_t alignment, size_t size) {
  return aligned_alloc(alignment, size);
}

typedef int64_t (*Local)(int64_t);
typedef void (*Listener)(int64_t *);
static pthread_t owner;

int64_t invoke(Local local, int64_t n) {
  owner = pthread_self();
  int64_t answer = local(n);
  return 100 * answer + local(-1);
}

/// Has something else in the registers that it preserves while it calls back.
int64_t busy(Local local, int64_t n) {
  // The assembler of macOS takes what follows a semicolon for a comment.
#if defined(__x86_64__)
  __asm__ volatile(
      "xor %%ebx, %%ebx\n xor %%r12d, %%r12d\n xor %%r13d, %%r13d\n"
      "xor %%r14d, %%r14d\n xor %%r15d, %%r15d"
      ::: "rbx", "r12", "r13", "r14", "r15", "cc");
#ifdef _WIN32
  __asm__ volatile("xor %%esi, %%esi\n xor %%edi, %%edi" ::: "rsi", "rdi", "cc");
#endif
#elif defined(__aarch64__)
  __asm__ volatile(
      "mov x19, #0\n mov x20, #0\n mov x21, #0\n mov x22, #0\n mov x23, #0\n"
      "mov x24, #0\n mov x25, #0\n mov x26, #0\n mov x27, #0\n mov x28, #0"
      ::: "x19", "x20", "x21", "x22", "x23", "x24", "x25", "x26", "x27", "x28");
#else
#error "Clear the preserved registers of this processor."
#endif
  // The registers come back only after this.
  volatile int64_t answer = invoke(local, n);
  return answer;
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
#ifndef _WIN32
  if (getenv("BLOCK_SIGABRT")) {
    sigset_t mask;
    if (sigemptyset(&mask) || sigaddset(&mask, SIGABRT) ||
        pthread_sigmask(SIG_BLOCK, &mask, NULL)) _Exit(75);
  }
#endif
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

/// The objects of dart_native_api.h that the tests send.
struct object {
  int32_t type;
  union {
    _Bool boolean;
    int32_t small;
    int64_t large;
    double number;
    const char *text;
    struct { int64_t id, origin; } port;
    struct { intptr_t length; struct object **values; } array;
    struct { int32_t type; intptr_t length; const uint8_t *values; } data;
    struct {
      int32_t type;
      intptr_t length;
      uint8_t *values;
      void *peer;
      void (*callback)(void *, void *);
    } lent;
  } value;
};

typedef int8_t (*Post)(int64_t, struct object *);
struct delivery { Post post; int64_t port; };
static int64_t returned;

static void take_back(void *isolate, void *peer) {
  returned += *(int64_t *)peer;
  free(peer);
}

static void *deliver(void *data) {
  struct delivery *to = data;
  int64_t *peer = malloc(sizeof *peer);
  uint16_t numbers[] = {1, 65535};
  static uint8_t bytes[] = {7, 8, 9}; // The receiver still reads them later.
  *peer = 5;
  struct object none = {0}, yes = {1, {.boolean = 1}};
  struct object small = {2, {.small = -3}}, large = {3, {.large = INT64_MIN}};
  struct object number = {4, {.number = 0.5}};
  struct object text = {5, {.text = "h\xc3\xa9"}};
  struct object data16 = {7, {.data = {5, 2, (uint8_t *)numbers}}};
  struct object lent = {8, {.lent = {2, 3, bytes, peer, take_back}}};
  struct object port = {9, {.port = {to->port, to->port}}};
  struct object *all[] = {&none, &yes,    &small, &large, &number,
                          &text, &data16, &lent,  &port};
  struct object root = {6, {.array = {9, all}}}, unknown = {12};
  if (to->post(to->port, &unknown) || to->post(0, &none)) abort();
  if (!to->post(to->port, &root)) abort();
  return NULL;
}

/// Posts from a thread that the program does not know.
void post_all(Post post, int64_t port) {
  struct delivery to = {post, port};
  pthread_t thread;
  pthread_create(&thread, NULL, deliver, &to);
  pthread_join(thread, NULL);
}

int64_t given_back(void) { return returned; }

static Post reply;

/// The handler of a native port. Sends back to the port that is first in the
/// list how much the rest is.
void add_up(int64_t port, struct object *message) {
  if (message->type != 6) abort();
  struct object **values = message->value.array.values, sum = {4};
  for (int i = 1; i < message->value.array.length; i++) {
    struct object *v = values[i];
    switch (v->type) {
      case 1: sum.value.number += v->value.boolean; break;
      case 2: sum.value.number += v->value.small; break;
      case 3: sum.value.number += (double)v->value.large; break;
      case 4: sum.value.number += v->value.number; break;
      case 5: sum.value.number += (double)strlen(v->value.text); break;
      case 7: sum.value.number += (double)v->value.data.length; break;
    }
  }
  reply(values[0]->value.port.id, &sum);
}

void reply_with(Post post) { reply = post; }

void introduce(Post post, int64_t to, int64_t port) {
  struct object object = {9, {.port = {port, port}}};
  post(to, &object);
}
