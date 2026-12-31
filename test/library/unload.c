#include <dlfcn.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#ifdef __linux__
#include <dirent.h>

static int descriptors(void) {
  DIR *dir = opendir("/proc/self/fd");
  if (!dir) return -1;
  int count = 0;
  while (readdir(dir)) count++;
  closedir(dir);
  return count;
}
#endif

// Returns once the last worker has let go of the library at [path].
static void gone(const char *path) {
  void *library;
  while ((library = dlopen(path, RTLD_NOW | RTLD_NOLOAD))) {
    dlclose(library);
    sched_yield();
  }
}

int main(int argc, char **argv) {
  if (argc != 2) return 2;
#ifdef __linux__
  int before = descriptors();
  if (before < 0) return 1;
#endif
  for (int i = 0; i < 3; i++) {
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) return 1;
    void (*start)(int64_t *) = (void (*)(int64_t *))dlsym(library, "start");
    int64_t value = 0;
    if (!start) return 1;
    start(&value);
    if (value != 42 || dlclose(library)) return 1;
    gone(argv[1]);
#ifdef __linux__
    if (descriptors() != before) return 1;
#endif
    puts("unloaded");
    fflush(stdout);
  }
  return 0;
}
