#include "steps.h"
#include <pthread.h>
#include <stdlib.h>

extern __attribute__((visibility("hidden"))) pthread_mutex_t gate;

static int64_t choose(int64_t x, int64_t y) {
  const int64_t sum = x + y;
  return sum < 0 ? y : sum;
}

int64_t step(int64_t x, int64_t y) {
  pthread_mutex_lock(&gate);
  int64_t result = choose(x, y);
  pthread_mutex_unlock(&gate);
  return result;
}

int64_t call_step(int64_t x, int64_t y) {
  pthread_mutex_lock(&gate);
  int64_t result = choose(x, y);
  pthread_mutex_unlock(&gate);
  return result;
}

int64_t direct_sum(int64_t x, int64_t y) {
  pthread_mutex_lock(&gate);
  int64_t result = x + y;
  pthread_mutex_unlock(&gate);
  return result;
}

int64_t record_sum(int64_t x, int64_t y) {
  pthread_mutex_lock(&gate);
  const struct { int64_t a, b; } pair = {x, y};
  int64_t result = pair.a + pair.b;
  pthread_mutex_unlock(&gate);
  return result;
}

int32_t narrow_step(int32_t x, int32_t y) {
  pthread_mutex_lock(&gate);
  int32_t result = x + y;
  pthread_mutex_unlock(&gate);
  return result;
}

// A fresh region for this list. The only escaping value is the sum.
typedef struct Node {
  int64_t value;
  struct Node *next;
} Node;

static int64_t sum(int64_t n) {
  if (n <= 0) return 0;
  if ((uint64_t)n > SIZE_MAX / sizeof(Node)) abort();
  Node *region = malloc(n * sizeof(Node));
  if (region == NULL) abort();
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
  pthread_mutex_lock(&gate);
  int64_t result = sum(n);
  pthread_mutex_unlock(&gate);
  return result;
}

int64_t list_sums(int64_t n) {
  pthread_mutex_lock(&gate);
  int64_t first = sum(n);
  int64_t second = sum(n + 1);
  pthread_mutex_unlock(&gate);
  return first + second;
}
