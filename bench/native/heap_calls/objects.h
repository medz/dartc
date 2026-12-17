#include <stdint.h>
typedef struct Obj Obj;
typedef union { Obj *next; int64_t h; } Tail;
struct Obj { int64_t tag, value; Tail tail[]; };
enum { RECT = 1, SQUARE, NODE, QUIET, LOUD, LINK };
typedef struct {
  uint8_t *base, *marks;
  Obj **top;
} Roots;

int64_t area(Obj *);
int64_t side(Obj *);
Obj *larger(Obj *, Obj *);
int64_t second(Obj *);
int64_t linkObjects(Obj *, Obj *, Roots *);
