#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

__attribute__((constructor)) static void start(void) {
  if (write(1, "open\n", 5) != 5) _exit(91);
}

uint8_t *exchange(uint8_t *peer) {
  if (!peer || peer[31] != 41) _exit(92);
  uint8_t *result = malloc(32);
  if (!result) _exit(93);
  result[31] = peer[31] + 1;
  free(peer);
  return result;
}

__attribute__((destructor)) static void finish(void) {
  if (write(1, "close\n", 6) != 6) _exit(94);
}
