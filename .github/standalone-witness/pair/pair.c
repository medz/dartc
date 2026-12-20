#include <stdint.h>
#include <stddef.h>

#if defined(__APPLE__) || defined(HOST)
#include <dlfcn.h>
typedef void *(*allocation)(size_t);
typedef void (*release)(void *);
#else
void *map_region(void *, size_t, int, int, int, size_t);
long unmap_region(void *, size_t);

// Each live pointer has an independent kernel mapping. The size held
// immediately below the result lets give() reclaim it without a size.
static void *take(size_t n) {
  if (n > INTPTR_MAX - 16) return NULL;
  size_t *p = map_region(NULL,n+16,3,0x22,-1,0);
  if ((uintptr_t)p >= (uintptr_t)-4095) return NULL;
  *p = n+16;
  return p+2;
}

static void give(void *p) {
  if (p) {
    size_t *base = (size_t *)p - 2;
    unmap_region(base,*base);
  }
}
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
