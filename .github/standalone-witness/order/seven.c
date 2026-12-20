#define _GNU_SOURCE
#include "steps.h"
#include <errno.h>
#include <linux/futex.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <unistd.h>

extern __attribute__((visibility("hidden"))) _Atomic uint32_t gate;

static void acquire(void) {
  uint32_t free = 0;
  if (atomic_compare_exchange_strong_explicit(
          &gate, &free, 1, memory_order_acquire, memory_order_relaxed))
    return;
  while (atomic_exchange_explicit(&gate, 2, memory_order_acquire) != 0) {
    if (syscall(SYS_futex, &gate, FUTEX_WAIT_PRIVATE, 2, NULL, NULL, 0) < 0 &&
        errno != EAGAIN && errno != EINTR)
      abort();
  }
}

static void release(void) {
  if (atomic_exchange_explicit(&gate, 0, memory_order_release) == 2 &&
      syscall(SYS_futex, &gate, FUTEX_WAKE_PRIVATE, 1, NULL, NULL, 0) < 0)
    abort();
}

__attribute__((cold, noinline)) static void await_idle(void) {
  acquire();
  release();
}

static inline void order(void) {
  if (atomic_load_explicit(&gate, memory_order_acquire)) await_idle();
}

static inline int64_t choose(int64_t x, int64_t y) {
  int64_t sum = x + y;
  order();
  return sum < 0 ? y : sum;
}

int64_t step(int64_t x, int64_t y) { return choose(x, y); }
int64_t call_step(int64_t x, int64_t y) { return choose(x, y); }

int64_t direct_sum(int64_t x, int64_t y) {
  int64_t z = x + y;
  order();
  return z;
}

int64_t record_sum(int64_t x, int64_t y) {
  const struct { int64_t first, second; } record = {x, y};
  int64_t z = record.first + record.second;
  order();
  return z;
}

int32_t narrow_step(int32_t x, int32_t y) {
  int32_t z = x + y;
  order();
  return z;
}

// As in the original integer/record control, the list outlives its
// construction. Acquire before allocation and release only after free.
typedef struct Node {
  int64_t value;
  struct Node *next;
} Node;

static int64_t sum(int64_t n) {
  if (n <= 0) return 0;
  if ((uint64_t)n > SIZE_MAX / sizeof(Node)) abort();
  Node *region = malloc(n * sizeof(Node));
  if (!region) abort();
  Node *head = NULL;
  for (int64_t i = 0; i < n; i++) {
    region[i] = (Node){i + 1, head};
    head = region + i;
  }
  int64_t result = 0;
  for (Node *p = head; p; p = p->next) result += p->value;
  free(region);
  return result;
}

int64_t list_sum(int64_t n) {
  acquire();
  int64_t result = sum(n);
  release();
  return result;
}

int64_t list_sums(int64_t n) {
  acquire();
  int64_t first = sum(n);
  int64_t second = sum(n + 1);
  release();
  return first + second;
}
