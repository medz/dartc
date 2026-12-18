#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef LIMIT
#define LIMIT 4000000
#endif
#ifndef ROUNDS
#define ROUNDS 4
#endif

typedef struct {
  uint64_t kind, type, count;
#ifdef PACKED
  uint64_t data[];
#else
  uint8_t data[];
#endif
} Bytes;
int64_t sieve(uint8_t *, int64_t);

#ifdef PHASES
#include <time.h>
static int64_t split, marking, counting;
static int64_t now(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t)) abort();
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
void start_count(void) { split = now(); }
#endif

#ifdef PACKED
#define COUNT(limit) ((limit) / 8 + 1)
#define EXTENT(limit) (((limit) / 64 + 1) * 8)
#else
#define COUNT(limit) ((limit) + 1)
#define EXTENT(limit) COUNT(limit)
#endif

// The sole allocation is unreachable at return. Reuse that space.
static int64_t run(Bytes *a, int64_t limit, uint64_t tag) {
  a->kind = tag;
  a->type = 0;
  a->count = COUNT(limit);
  memset(a->data, 0, EXTENT(limit));
#ifdef PHASES
  int64_t start = now(), result = sieve((uint8_t *)a->data, limit);
  int64_t end = now();
  if (split <= start || split >= end) abort();
  marking += split - start;
  counting += end - split;
  return result;
#else
  return sieve((uint8_t *)a->data, limit);
#endif
}

int main(void) {
  Bytes *a = malloc(sizeof(Bytes) + EXTENT(LIMIT));
  if (!a) return 1;
  for (int i = 0; i < ROUNDS; ++i) {
    printf("%lld\n", (long long)run(a, LIMIT, 1));
    printf("%lld\n", (long long)run(a, LIMIT, 2));
  }
#ifdef PHASES
  printf("%lld %lld\n", (long long)marking, (long long)counting);
#endif
  free(a);
}
