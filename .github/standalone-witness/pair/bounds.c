#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

extern void *take(size_t);
extern void give(void *);

// Run in a real C consumer so pointer alignment and null results are
// observable even when the Dart caller only writes bytes.
static unsigned char *live[68];
static size_t size[68];

static void acquire(int i, size_t n) {
  unsigned char *p = take(n);
  assert(p && !((uintptr_t)p % 16));
  for (int j = 0; j < 68; ++j) if (live[j]) {
    uintptr_t a = (uintptr_t)p, b = (uintptr_t)live[j];
    assert(a != b);
    assert(a < b ? n <= b - a : size[j] <= a - b);
  }
  live[i] = p;
  size[i] = n;
  memset(p, i+1, n);
}

static void release(int i) {
  assert(live[i]);
  for (size_t j = 0; j < size[i]; ++j)
    assert(live[i][j] == i+1);
  give(live[i]);
  live[i] = NULL;
}

int main(void) {
  give(NULL);
  assert(take(SIZE_MAX) == NULL);
  assert(take(SIZE_MAX-15) == NULL);
  assert(take((size_t)INTPTR_MAX-15) == NULL);
  assert(take((size_t)INTPTR_MAX) == NULL);
  // Exercise the high bit, every other position with all other bits set,
  // and several live mappings outside the word even after freeing slots.
  for (int i = 0; i < 64; ++i) acquire(i, (size_t)i+1);
  acquire(64, 0);
  acquire(65, 64);
  acquire(66, 65);
  acquire(67, 65537);
  for (unsigned n = 0; n <= 64; ++n) {
    for (int i = 0; i < 64; ++i) {
      int j = (i * 13 + 5) % 64;
      release(j);
      acquire(j, n);
    }
  }
  for (int i = 0; i < 68; ++i) release((i * 19) % 68);
  for (int i = 0; i < 64; ++i) acquire(i, 64);
  for (int i = 63; i >= 0; --i) release(i);
  for (size_t n = 4095; n <= 4097; ++n) {
    acquire(0,n);
    release(0);
  }
  puts("alignment overlap coverage release ok");
}
