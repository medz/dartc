#include <dlfcn.h>
#include <inttypes.h>
#include <stdio.h>

// Loads the library named on the command line, as a plugin host would, and
// calls its exports through the addresses the loader resolves.
int main(int argc, char **argv) {
  if (argc != 2) return 2;
  void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (library == NULL) {
    fprintf(stderr, "%s\n", dlerror());
    return 1;
  }
  int64_t (*step)(int64_t, int64_t) =
      (int64_t (*)(int64_t, int64_t))dlsym(library, "step");
  int64_t (*list_sum)(int64_t) = (int64_t (*)(int64_t))dlsym(library, "list_sum");
  if (step == NULL || list_sum == NULL) return 1;
  int64_t total = 0;
  for (int64_t n = 0; n < 2000; n++) {
    total += list_sum(n);
  }
  printf("%" PRId64 " %" PRId64 "\n", step(2, 3), total);
  return 0;
}
