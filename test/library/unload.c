#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  for (int i = 0; i < 3; i++) {
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) return 1;
    void (*start)(int64_t *) = (void (*)(int64_t *))dlsym(library, "start");
    int64_t value = 0;
    if (!start) return 1;
    start(&value);
    if (value != 42 || dlclose(library)) return 1;
    puts("unloaded");
    fflush(stdout);
  }
  return 0;
}
