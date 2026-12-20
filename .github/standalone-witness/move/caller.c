#include "hot.h"
#include <errno.h>
#include <pthread.h>

extern void *move_bytes(void *, const void *, size_t);

#if EXTRA
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int request; // idle, move, stop
static unsigned char *target, *source;
static size_t bytes;
static void *serve(void *arg) {
  pthread_mutex_lock(&lock);
  for (;;) {
    while (request == 0) pthread_cond_wait(&changed, &lock);
    if (request == 2) break;
    pthread_mutex_unlock(&lock);
    if (move_bytes(target, source, bytes) != target) abort();
    pthread_mutex_lock(&lock);
    request = 0;
    pthread_cond_signal(&changed);
  }
  pthread_mutex_unlock(&lock);
  return arg;
}
#endif

static unsigned char mark(size_t i) {
  return i % 4096 == 0 ? (unsigned char)(19 + (i / 4096) * 73) : 0;
}
static size_t number(char *s, size_t low, size_t high) {
  char *end;
  errno = 0;
  unsigned long n = strtoul(s, &end, 10);
  if (errno || s == end || *end) exit(64);
  if (n < low || n > high) { write_integer(64); exit(0); }
  return n;
}

int main(int argc, char **argv) {
  if (argc != 4) return 64;
  size_t n = number(argv[1], 2, 1UL << 26);
  size_t times = number(argv[2], 1, 1UL << 25);
  size_t mode = number(argv[3], 0, 2);
  unsigned char *src = calloc(n + 1, 1);
  unsigned char *dst = mode == 0 ? calloc(n + 1, 1) : src;
  if (!src || !dst) abort();
  size_t to = mode == 2 ? 0 : 1, from = mode == 2 ? 1 : 0;
  for (size_t i = 0; i <= n; i += 4096) src[i] = mark(i);
  int64_t total = 0;
  write_integer(1);
  size_t first = n;
#if EXTRA
  pthread_t worker;
  int active = mode == 0 && n >= (4UL << 20) &&
      pthread_create(&worker, NULL, serve, NULL) == 0;
  if (active) {
    first = n / 2;
    source = src + from + first;
    target = dst + to + first;
    bytes = n - first;
  }
#endif
  for (size_t i = 0; i < times; ++i) {
    if (mode == 0) src[n - 1] = (unsigned char)i;
    if (to > 1 || from > 1 || n > (n + 1) - to || n > (n + 1) - from) abort();
#if EXTRA
    if (active) {
      pthread_mutex_lock(&lock);
      request = 1;
      pthread_cond_signal(&changed);
      pthread_mutex_unlock(&lock);
    }
#endif
    if (move_bytes(dst + to, src + from, first) != dst + to) abort();
#if EXTRA
    if (active) {
      pthread_mutex_lock(&lock);
      while (request) pthread_cond_wait(&changed, &lock);
      pthread_mutex_unlock(&lock);
    }
#endif
    total += dst[mode == 2 ? 0 : n];
  }
  write_integer(total);
  for (size_t i = 0; i < n; i += 4096) {
    unsigned char expected;
    size_t at;
    if (!mode) {
      at = i + 1;
      expected = i == n - 1 ? (times-1)&255 : mark(i);
    } else if (mode == 1) {
      at = i + times > n ? n : i + times;
      expected = mark(at < times ? 0 : at - times);
    } else {
      at = i < times ? 0 : i - times;
      expected = mark(at + times > n ? n : at + times);
    }
    if (dst[at] != expected) return 1;
  }
  if ((!mode && dst[0] != 0) || (mode == 1 && dst[0] != mark(0)) ||
      (mode == 2 && dst[n] != mark(n))) return 1;
#if EXTRA
  if (active) {
    pthread_mutex_lock(&lock);
    request = 2;
    pthread_cond_signal(&changed);
    pthread_mutex_unlock(&lock);
    if (pthread_join(worker, NULL)) return 1;
  }
#endif
  if (dst != src) free(dst);
  free(src);
  return 0;
}
