#include <stdint.h>
#include <stddef.h>

#if defined(__APPLE__) || defined(HOST)
#include <dlfcn.h>
typedef void *(*allocation)(size_t);
typedef void (*release)(void *);
#else
void *take(size_t);
void give(void *);
#endif

int exercise(int64_t n) {
#if defined(__APPLE__) || defined(HOST)
  void *handle = dlopen(NULL, RTLD_NOW | RTLD_LOCAL);
  if (!handle) return 1;
  allocation take = (allocation)dlsym(handle,"malloc");
  if (!take) return 1;
  release give = (release)dlsym(handle,"free");
  if (!give) return 1;
#endif
  for (int64_t i=0; i<n; ++i) {
    void *first = take(32);
    void *second = take(48);
    give(first);
    give(second);
  }
#if defined(__APPLE__) || defined(HOST)
  dlclose(handle);
#endif
  return 0;
}
