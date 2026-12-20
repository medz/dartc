#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

// This module owns the two names in an explicit dlopen scope. Nothing
// returned here may be released by the process or by a private allocator.
static _Alignas(16) uint8_t storage[32];
static int got;

__attribute__((constructor)) static void loaded(void) {
  if (write(1, "open\n", 5) != 5) _exit(80);
}

void *malloc(size_t n) {
  if (n != sizeof storage || got || write(1, "take\n", 5) != 5) _exit(81);
  got = 1;
  return storage;
}

void free(void *arg) {
  if (got != 1 || arg != storage || write(1, "give\n", 5) != 5) _exit(82);
  got = 2;
}

__attribute__((destructor)) static void unloaded(void) {
  if (got != 2 || write(1, "close\n", 6) != 6) _exit(83);
}
