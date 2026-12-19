#include <dlfcn.h>
#include <inttypes.h>
#include <stdio.h>
#ifdef __APPLE__
#include <mach/mach.h>
#endif

// The bytes of address space this process has reserved.
static uint64_t reserved(void) {
#ifdef __APPLE__
  task_vm_info_data_t info;
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
  return info.virtual_size;
#else
  uint64_t pages = 0;
  FILE *statm = fopen("/proc/self/statm", "r");
  if (statm == NULL || fscanf(statm, "%" SCNu64, &pages) != 1) return 0;
  fclose(statm);
  return pages * 4096;
#endif
}

// Loads the library named on the command line, as a plugin host would, and
// calls its exports through the addresses the loader resolves. Unloading it
// returns its heap, so loading it again reserves no more address space.
int main(int argc, char **argv) {
  if (argc != 2) return 2;
  uint64_t first = 0;
  for (int round = 0; round < 3; round++) {
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (library == NULL) {
      fprintf(stderr, "%s\n", dlerror());
      return 1;
    }
    int64_t (*step)(int64_t, int64_t) =
        (int64_t (*)(int64_t, int64_t))dlsym(library, "step");
    int64_t (*list_sum)(int64_t) =
        (int64_t (*)(int64_t))dlsym(library, "list_sum");
    if (step == NULL || list_sum == NULL) return 1;
    int64_t total = 0;
    for (int64_t n = 0; n < 2000; n++) {
      total += list_sum(n);
    }
    if (round == 0) printf("%" PRId64 " %" PRId64 "\n", step(2, 3), total);
    if (dlclose(library) != 0) return 1;
    if (round == 0) first = reserved();
  }
  uint64_t grown = reserved() - first;
  if (grown >= (uint64_t)1 << 30) {
    fprintf(stderr, "unloading kept %" PRIu64 " bytes\n", grown);
    return 1;
  }
  return 0;
}
