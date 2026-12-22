/* What the callers of these notes define for both kernels. */
#include "control.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

void exhausted(void) {
  fputs("Out of memory.\n", stderr);
  exit(1);
}

void outside(void) {
  fputs("Index out of range.\n", stderr);
  exit(1);
}

void *widen(Heap *heap, const void *storage, size_t bytes) {
  return memcpy(take(heap, 2 * bytes), storage, bytes);
}

/* Reserves addresses. A page takes memory when it is first written. */
static inline Heap reserve(void) {
  size_t bytes = (size_t)1 << 30;
  char *start = mmap(NULL, bytes, PROT_READ | PROT_WRITE,
    MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
  if (start == MAP_FAILED) exhausted();
  return (Heap){start, start + bytes};
}

static inline int64_t input(const char *digits) {
  char *end;
  int64_t value = strtoll(digits, &end, 10);
  if (end == digits || *end) exit(1);
  return value;
}
