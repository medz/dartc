#include "app.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

typedef int (*start)(pthread_t *, const pthread_attr_t *, void *(*)(void *),
                     void *);

static atomic_int threads;

/// What the library calls instead of the function of iOS. On Android it asks
/// the kernel for threads, which ../parallel/linux.c observes.
int pthread_create(pthread_t *thread, const pthread_attr_t *attributes,
                   void *(*body)(void *), void *argument) {
  threads++;
  return ((start)dlsym(RTLD_NEXT, "pthread_create"))(thread, attributes, body,
                                                     argument);
}

static int64_t host(int64_t n) { return triple(n) * 100; }

int main(int count, char **arguments) {
  uint8_t text[256];
  describe(text);
  puts((char *)text);
  printf("%lld\n", (long long)relay(host, 3));
  printf("%lld\n", (long long)store(1000));
  bool known = false, fails = false;
  reach(1, &known, &fails);
  printf("%d %d\n", known, fails);
  bool refused = false, isRead = false;
  secure(count > 1 ? atoi(arguments[1]) : 1, &refused, &isRead);
  printf("%d %d\n", refused, isRead);
  int before = threads;
  double serial = dependent(20000000);
  int alone = threads - before;
  double both = independent(20000000);
  printf("%g %d %g %d\n", serial, alone, both, threads - before > 0);
  return 0;
}
