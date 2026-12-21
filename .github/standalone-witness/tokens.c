#include <stddef.h>
#include <unistd.h>

static _Alignas(16) unsigned char bytes[48];
static int count;

void *malloc(size_t n) {
  if (n != sizeof(bytes) || count++ || write(1, "taken\n", 6) != 6) _exit(79);
  return bytes;
}

void free(void *p) {
  if (p != bytes || count != 1 || write(1, "freed\n", 6) != 6) _exit(80);
  count = 0;
}

__attribute__((destructor)) static void close_library(void) {
  if (count || write(1, "closed\n", 7) != 7) _exit(81);
}
