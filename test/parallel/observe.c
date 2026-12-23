// Observe creation and join from outside the generated program.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#else
#include <sched.h>
#include <sys/sysinfo.h>
#endif

static pthread_t owner;

__attribute__((constructor)) static void record_owner(void) {
  owner = pthread_self();
#ifdef __APPLE__
  // Programs of the system that the test starts cannot load this library.
  unsetenv("DYLD_INSERT_LIBRARIES");
#endif
}

int64_t dartc_test_owner(void) {
  return pthread_equal(owner, pthread_self());
}

static int lease;

static void check_release(void) {
  if (lease != 2) abort();
}

void *dartc_test_token(void) {
  if (lease || atexit(check_release)) abort();
  lease = 1;
  return &lease;
}

int64_t dartc_test_invoke(int64_t (*callback)(int64_t), int64_t n) {
  if (!dartc_test_owner() || lease != 1) abort();
  int64_t result = callback(n);
  if (lease != 1) abort();
  return result;
}

void dartc_test_release(void *token) {
  if (!dartc_test_owner() || token != &lease || lease != 1) abort();
  lease = 2;
}

// A scalar ABI says nothing about access to shared state or affinity.
int64_t dartc_test_mark(int64_t digit) {
  static int64_t log;
  if (!dartc_test_owner()) return -1;
  return log = 10 * log + digit;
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

#ifdef __APPLE__
#define CREATE observe_create
#define JOIN observe_join
#define NOW observe_time
#define CPUS processors
#define NEXT(name) name
static int load(int *name, u_int n, void *out, size_t *size,
                void *value, size_t bytes) {
  if (getenv("TEST_CPUS") && n == 2 && name[0] == CTL_VM && name[1] == VM_LOADAVG) {
    struct loadavg *avg = out;
    avg->fscale = 2048;
    avg->ldavg[0] = pressure() * 2048;
    return 0;
  }
  return sysctl(name, n, out, size, value, bytes);
}
#else
#define CREATE pthread_create
#define JOIN pthread_join
#define NOW clock_gettime
#define CPUS sysconf
#define NEXT(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))
int sysinfo(struct sysinfo *info) {
  if (!getenv("TEST_CPUS") && !getenv("TEST_LOAD")) return NEXT(sysinfo)(info);
  info->loads[0] = pressure() << 16;
  return 0;
}
int sched_getaffinity(pid_t pid, size_t size, cpu_set_t *set) {
  const char *cpus = getenv("TEST_CPUS");
  if (!cpus) return NEXT(sched_getaffinity)(pid, size, set);
  CPU_ZERO_S(size, set);
  for (int i = 0; i < atoi(cpus); ++i) CPU_SET_S(2*i, size, set);
  return 0;
}
#endif

long CPUS(int name) {
  const char *cpus = getenv("TEST_CPUS");
  if (name == _SC_NPROCESSORS_ONLN && cpus) return atoi(cpus);
  return NEXT(sysconf)(name);
}

int NOW(clockid_t clock, struct timespec *ts) {
  if (clock == CLOCK_MONOTONIC && getenv("TEST_CPUS")) {
    // Advance through multiple pressure samples without sleeping.
    static _Thread_local unsigned ticks;
    ts->tv_sec = 1 + ticks++ / 32;
    ts->tv_nsec = current && getenv("TEST_LAG") ? 1000000 : 0;
    return 0;
  }
  return NEXT(clock_gettime)(clock, ts);
}

static int64_t nanos(clockid_t clock) {
  struct timespec t;
  NEXT(clock_gettime)(clock, &t);
  return t.tv_sec * 1000000000LL + t.tv_nsec;
}

int CREATE(pthread_t *thread, const pthread_attr_t *attr,
           void *(*entry)(void *), void *arg) {
  // A self-hosted compiler can also start unrelated runtime threads.
  const char *offset = getenv("PROBE_ENTRY");
  if (offset) {
    Dl_info info;
    if (!dladdr((void *)entry, &info) ||
        (uintptr_t)entry - (uintptr_t)info.dli_fbase != strtoull(offset, NULL, 16))
      return NEXT(pthread_create)(thread, attr, entry, arg);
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
  int result = NEXT(pthread_create)(thread, attr, run, s);
  if (result) {
    free(s);
    return result;
  }
  s->thread = *thread;
  current = s;
  s->caller_cpu = nanos(CLOCK_THREAD_CPUTIME_ID);
  return result;
}

int JOIN(pthread_t thread, void **result) {
  struct sample *s = current;
  if (!s || !pthread_equal(s->thread, thread)) return NEXT(pthread_join)(thread, result);
  int64_t caller = nanos(CLOCK_THREAD_CPUTIME_ID) - s->caller_cpu;
  int status = NEXT(pthread_join)(thread, result);
  if (!status) {
    int64_t wall = nanos(CLOCK_MONOTONIC) - s->start;
    fprintf(stderr, "joined %lld %lld %lld\n", (long long)caller,
            (long long)s->worker_cpu, (long long)wall);
    current = s->parent;
    free(s);
  }
  return status;
}

#ifdef __APPLE__
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hooks[] = {
  {CREATE, pthread_create}, {JOIN, pthread_join}, {CPUS, sysconf},
  {NOW, clock_gettime}, {load, sysctl}
};
#endif
