#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

int64_t runSum(int64_t);
uint64_t parse(const unsigned char *, uint64_t *);

#ifdef MANUAL
char *digits(uint32_t value, char *end);
#else
static char *digits(uint32_t value, char *end) {
  *--end = '\n';
  do {
    *--end = '0' + value % 10;
    value /= 10;
  } while (value);
  return end;
}
#endif

static int emit(const char *p, size_t n) {
  while (n) {
    ssize_t k = write(1, p, n);
    if (k > 0) {
      p += k;
      n -= k;
      continue;
    }
    if (!k) errno = EIO;
    if (errno == EINTR) continue;
    if (errno == EAGAIN) {
      struct pollfd fd = {1, POLLOUT, 0};
      if (poll(&fd, 1, -1) == 1 || errno == EINTR) continue;
    }
#ifdef __linux__
    if (errno == EPIPE) return 0;
#endif
    perror("write");
    return 1;
  }
  return 0;
}

int main(int argc, char **argv) {
#ifdef __linux__
  signal(SIGPIPE, SIG_IGN);
#endif
  enum { cap = REPEATS <= 4096 / 11 ? REPEATS * 11 : 4096 };
  char bytes[cap], *end = bytes + cap, *p = end;
  size_t width = 0, need = REPEATS > 1 && isatty(1) ? cap : 11;
  for (unsigned i = 0; i < REPEATS; i++) {
    uint64_t seed;
    if (argc != 2 || !parse((const unsigned char *)argv[1], &seed)) return 1;
    uint32_t value = runSum(seed);
    char *last = p;
    p = width ? p - width : digits(value, p);
    if (p - bytes < need || i + 1 == REPEATS) {
      if (emit(p, end - p)) return 1;
      width = last - p;
      p = end;
    }
  }
  return 0;
}
