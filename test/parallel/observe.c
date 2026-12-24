// Observe creation and join from outside the generated program.
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <sys/sysctl.h>

__attribute__((constructor)) static void leave(void) {
  // Programs of the system that the test starts cannot load this library.
  unsetenv("DYLD_INSERT_LIBRARIES");
}

struct sample {
  void *(*entry)(void *);
  void *argument;
  pthread_t caller, thread;
  int64_t start, caller_cpu, worker_cpu;
  struct sample *parent;
};
static _Thread_local struct sample *current;
static _Thread_local int creations;

static int pressure(void) {
  static _Thread_local const char *next;
  if (!next) next = getenv("TEST_LOAD");
  if (!next) return 0;
  char *end;
  long value = strtol(next, &end, 10);
  if (*end == ',') next = end + 1;
  return (int)value;
}

static int64_t nanos(clockid_t clock);

static void *run(void *argument) {
  struct sample *s = argument;
  if (pthread_equal(pthread_self(), s->caller)) abort();
  int64_t start = nanos(CLOCK_THREAD_CPUTIME_ID);
  void *result = s->entry(s->argument);
  s->worker_cpu = nanos(CLOCK_THREAD_CPUTIME_ID) - start;
  return result;
}

static int observe_load(int *name, u_int n, void *out, size_t *size,
                void *value, size_t bytes) {
  if (getenv("TEST_CPUS") && n == 2 && name[0] == CTL_VM && name[1] == VM_LOADAVG) {
    struct loadavg *avg = out;
    avg->fscale = 2048;
    avg->ldavg[0] = pressure() * 2048;
    return 0;
  }
  return sysctl(name, n, out, size, value, bytes);
}

static long observe_processors(int name) {
  const char *cpus = getenv("TEST_CPUS");
  if (name == _SC_NPROCESSORS_ONLN && cpus) return atoi(cpus);
  return sysconf(name);
}

static int observe_time(clockid_t clock, struct timespec *ts) {
  if (clock == CLOCK_MONOTONIC && getenv("TEST_CPUS")) {
    // Advance through multiple pressure samples without sleeping.
    static _Thread_local unsigned ticks;
    ts->tv_sec = 1 + ticks++ / 32;
    ts->tv_nsec = current && getenv("TEST_LAG") ? 1000000 : 0;
    return 0;
  }
  return clock_gettime(clock, ts);
}

static int64_t nanos(clockid_t clock) {
  struct timespec t;
  clock_gettime(clock, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static int observe_create(pthread_t *thread, const pthread_attr_t *attr,
           void *(*entry)(void *), void *arg) {
  // A self-hosted compiler can also start unrelated runtime threads.
  const char *offset = getenv("PROBE_ENTRY");
  if (offset) {
    Dl_info info;
    if (!dladdr((void *)entry, &info) ||
        (uintptr_t)entry - (uintptr_t)info.dli_fbase != strtoull(offset, NULL, 16))
      return pthread_create(thread, attr, entry, arg);
  }
  const char *fail = getenv("FAIL_CREATE");
  if (fail && ++creations == atoi(fail)) {
    fprintf(stderr, "create failed\n");
    return EAGAIN;
  }
  struct sample *s = malloc(sizeof(*s));
  s->entry = entry;
  s->argument = arg;
  s->caller = pthread_self();
  s->parent = current;
  s->start = nanos(CLOCK_MONOTONIC);
  int result = pthread_create(thread, attr, run, s);
  if (result) {
    free(s);
    return result;
  }
  s->thread = *thread;
  current = s;
  s->caller_cpu = nanos(CLOCK_THREAD_CPUTIME_ID);
  return result;
}

static int observe_join(pthread_t thread, void **result) {
  struct sample *s = current;
  if (!s || !pthread_equal(s->thread, thread)) return pthread_join(thread, result);
  int64_t caller = nanos(CLOCK_THREAD_CPUTIME_ID) - s->caller_cpu;
  int status = pthread_join(thread, result);
  if (!status) {
    int64_t wall = nanos(CLOCK_MONOTONIC) - s->start;
    fprintf(stderr, "joined %lld %lld %lld\n", (long long)caller,
            (long long)s->worker_cpu, (long long)wall);
    current = s->parent;
    free(s);
  }
  return status;
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hooks[] = {
  {observe_create, pthread_create}, {observe_join, pthread_join},
  {observe_processors, sysconf}, {observe_time, clock_gettime}, {observe_load, sysctl}
};
