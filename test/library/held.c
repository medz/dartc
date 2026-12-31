#include "held.h"
#include <dlfcn.h>
#include <stdlib.h>

// What the objects of a library hold is given back when that is unloaded, but
// not when the process ends, since the host can have nothing to do so any more.

static int ended, over;

static void end(void *token) {
  if (over) _Exit(9);
  ended += *(int *)token;
}

static void finish(void) { over = 1; }

int main(int argc, char **argv) {
  int token = 5;
  void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (library == NULL) return 1;
  __typeof__(hold) *call = (__typeof__(hold) *)dlsym(library, "hold");
  call(end, &token);
  // Runs before what the library registered in the call.
  if (atexit(finish)) return 1;
  if (argc == 2) exit(7);
  if (dlclose(library)) return 1;
  return ended == 5 ? 0 : 2;
}
