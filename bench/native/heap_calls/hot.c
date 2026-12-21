// On Darwin timestamp the marker and result in the writer. CLOCK_MONOTONIC
// can quantize both writes to the same microsecond on short inputs.
#include <string.h>
#include <time.h>
#include <unistd.h>

static ssize_t observe_write(int fd, const void *data, size_t size) {
  static struct timespec stamps[2];
  static int lines;
  if (fd != STDOUT_FILENO || lines == 2 || !size) return write(fd, data, size);
  if (lines && clock_gettime(CLOCK_MONOTONIC_RAW, &stamps[1])) _exit(1);
  const char *bytes = data;
  if (memchr(data, '\n', size) != bytes + size - 1) _exit(1);
  if (write(fd, data, size) != (ssize_t)size) _exit(1);
  if (lines++ == 0) {
    if (size != 2 || bytes[0] != '1') _exit(1);
    if (clock_gettime(CLOCK_MONOTONIC_RAW, &stamps[0])) _exit(1);
  } else if (write(3, stamps, sizeof stamps) != sizeof stamps) {
    _exit(1);
  }
  return size;
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hooks[] = {
  {observe_write, write}
};
