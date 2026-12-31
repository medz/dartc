// Loads the library of dartc that the first argument names, calls it with the
// others and unloads it, three times.
#include <dlfcn.h>
#include <sched.h>
#include <stdio.h>

#include "dartc.h"

typedef void (*run_function)(int32_t, const char *const *, dartc_write, void *,
                             int32_t *);

int main(int argc, char **argv) {
  if (argc < 2) return 2;
  for (int i = 0; i < 3; i++) {
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) return 1;
    run_function run = (run_function)dlsym(library, "dartc_run");
    if (!run) return 1;
    int32_t exit_code = -1;
    run(argc - 2, (const char *const *)argv + 2, NULL, NULL, &exit_code);
    printf("exit %d\n", exit_code);
    if (dlclose(library)) return 1;
    // The last isolate that helped it lets go of it soon.
    while ((library = dlopen(argv[1], RTLD_NOW | RTLD_NOLOAD))) {
      dlclose(library);
      sched_yield();
    }
  }
  puts("unloaded");
  return 0;
}
