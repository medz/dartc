// What the C library needs to load a function, without the work of the two
// features: cc -O2 -shared -fPIC -DLIBRARY control.c -o control.so
// and cc -O2 control.c -o control
#ifdef LIBRARY
int keys(int seed) { return seed * 2; }
#else
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

static long now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000000 + t.tv_nsec / 1000;
}

int main(int count, char **arguments) {
  char path[4096];
  snprintf(path, sizeof path, "%s.so", arguments[0]);
  for (int i = 1; i < count; i++) {
    const long start = now();
    void *library = dlopen(path, RTLD_NOW);
    if (!library) return puts(dlerror()), 1;
    int (*keys)(int) = (int (*)(int))dlsym(library, "keys");
    const int result = keys(i);
    struct rusage use;
    getrusage(RUSAGE_SELF, &use);
#ifdef __APPLE__
    use.ru_maxrss >>= 10;
#endif
    printf("%d in %ld us, %ld KiB\n", result, now() - start, use.ru_maxrss);
  }
}
#endif
