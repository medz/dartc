// Timestamp the marker and result in the writer. Scheduling the measuring
// parent after both writes must not turn a long computation into two reads.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#define OBSERVE observe_write
#define FORWARD write
#else
#define OBSERVE write
#define FORWARD ((__typeof__(&write))dlsym(RTLD_NEXT, "write"))
#endif

ssize_t OBSERVE(int fd, const void *data, size_t size) {
  static struct timespec stamps[2];
  static int lines;
  if (fd != STDOUT_FILENO || lines == 2 || !size) return FORWARD(fd, data, size);
  if (lines && clock_gettime(CLOCK_MONOTONIC, &stamps[1])) _exit(1);
  const char *bytes = data;
  if (memchr(data, '\n', size) != bytes + size - 1) _exit(1);
  if (FORWARD(fd, data, size) != (ssize_t)size) _exit(1);
  if (lines++ == 0) {
    if (size != 2 || bytes[0] != '1') _exit(1);
    if (clock_gettime(CLOCK_MONOTONIC, &stamps[0])) _exit(1);
  } else if (FORWARD(3, stamps, sizeof stamps) != sizeof stamps) {
    _exit(1);
  }
  return size;
}

#ifdef __APPLE__
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hooks[] = {
  {OBSERVE, write}
};
#endif
