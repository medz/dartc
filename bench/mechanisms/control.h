/* What the callers, C kernels and assembly of these notes share. */
#ifdef __ASSEMBLER__

#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
.section .note.GNU-stack,"",%progbits
#endif
.text

#else

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Memory taken in order. A round that takes from a copy of the heap gives
   its memory back with the copy. */
typedef struct Heap { char *next, *limit; } Heap;

/* What a failed check calls: no memory left, or an index out of range. */
_Noreturn void exhausted(void);
_Noreturn void outside(void);

static inline void *take(Heap *heap, size_t bytes) {
  char *start = heap->next;
  if ((size_t)(heap->limit - start) < bytes) exhausted();
  heap->next = start + bytes;
  return start;
}

/* Copies the storage of a full list to twice the room. */
void *widen(Heap *heap, const void *storage, size_t bytes);

#endif
