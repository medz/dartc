#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

typedef struct { uint32_t tag; uint8_t armed, color; uint16_t padding; } Header;
enum { NODE=1, PADDED, POINT, SQUARE, RECT, FIRST, SECOND, CLOSURE };

typedef struct Node Node;
struct Node {
  Header h;
#ifdef LINKS
  Node *next;
  int64_t value;
#else
  int64_t value;
#ifdef WIDE
  int64_t field[100];
#endif
  Node *next;
#endif
};
typedef struct Padded Padded;
struct Padded { Header h; int64_t value; Padded *next; int64_t extra; };
typedef struct { Header h; void *target; } Holder;
typedef struct { Header h; int64_t a, b; } Pair;

typedef struct {
  uint8_t *cursor, *limit;
  void **roots, **top;
} Arena;
void refill(Arena *, size_t);

static inline void *reserve(Arena *a, size_t bytes) {
  if ((size_t)(a->limit - a->cursor) < bytes) refill(a, bytes);
  void *result = a->cursor;
  a->cursor += bytes;
  return result;
}
static inline void remember(Arena *a, Header *o) {
  if (o->armed) {
    o->armed = 0;
    *a->top++ = o;
  }
}
Node *build(Arena *, int64_t);
#ifdef LINKS
int64_t check(Node *, int64_t);
Padded *padded(Arena *, int64_t);
int64_t sum(Padded *);
#else
int64_t sum(Node *);
#endif
