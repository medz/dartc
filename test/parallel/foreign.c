// What programs call in C while threads share their work.
#include <stdint.h>
#include <stdlib.h>

static _Thread_local int owns;

// Runs on the thread that opens the library.
__attribute__((constructor)) static void own(void) { owns = 1; }

int64_t dartc_test_owner(void) { return owns; }

static int lease;

static void check_release(void) {
  if (lease != 2) abort();
}

void *dartc_test_token(void) {
  if (lease || atexit(check_release)) abort();
  lease = 1;
  return &lease;
}

int64_t dartc_test_invoke(int64_t (*callback)(int64_t), int64_t n) {
  if (!owns || lease != 1) abort();
  int64_t result = callback(n);
  if (lease != 1) abort();
  return result;
}

void dartc_test_release(void *token) {
  if (!owns || token != &lease || lease != 1) abort();
  lease = 2;
}

// A scalar ABI says nothing about access to shared state or affinity.
int64_t dartc_test_mark(int64_t digit) {
  static int64_t log;
  if (!owns) return -1;
  return log = 10 * log + digit;
}
