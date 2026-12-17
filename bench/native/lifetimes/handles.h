#include <stdint.h>
#include <stddef.h>

typedef struct { int64_t id; } Key;
typedef struct Binding Binding;
struct Binding { const Key *key; Key *value; Binding *next; };
typedef struct Event Event;
struct Event { const Key *key; Event *next; const Key *target; Key *token; };
_Static_assert(sizeof(void *) == 8 && offsetof(Binding, next) == 16 &&
               offsetof(Event, next) == 8, "field offsets in the kernels");

Binding *lookup(Binding *, const Key *);
Event *detach(Event *, const Key *);
int64_t respond(int64_t n);
