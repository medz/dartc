#include "nodes.h"
#include "hot.h"
#include <sys/mman.h>

_Static_assert(sizeof(Node) == 24, "reference ABI");

int main(int argc, char **argv) {
  if (argc == 2) {
    Node slots[3];
    slots[2].tag = 99;
    if (build_and_sum(slots, slots, 0) != 0 ||
        build_and_sum(slots, slots + 2, 2) != 3 ||
        build_and_sum(slots, slots + 2, 3) != -1 ||
        slots[2].tag != 99) return 1;
    return 0;
  }
#ifdef MARK
  write_integer(1);
#endif
  const size_t capacity = VARY ? 1999 : 1000;
  const size_t bytes = capacity * sizeof(Node);
  Node *base = mmap(NULL, bytes, PROT_READ | PROT_WRITE,
                    MAP_ANON | MAP_PRIVATE, -1, 0);
  if (base == MAP_FAILED) return 1;
  int64_t result = 0;
  for (int r = 0; r < ROUNDS; ++r) {
    for (int n = 0; n < 2000; ++n) {
      int64_t sum = build_and_sum(base, base + capacity, VARY ? n : 1000);
      if (sum < 0) return 1;
      result += sum;
    }
  }
  if (munmap(base, bytes)) return 1;
  write_integer(result);
  return 0;
}
