#include <stdint.h>
typedef struct Cell Cell;
struct Cell { uintptr_t tag; union { uint64_t value; Cell *next; } u; Cell *link; };
typedef struct {
  uint8_t *cursor, *limit, *base, *marks;
  Cell **top;
} Heap;

#ifdef MIXED
Cell *publish(Cell *, Cell *, Cell *);
Cell *install(Heap *, Cell *, uint64_t, Cell *);
#else
void install(Heap *, Cell *, uint64_t);
#endif
