#include <stdint.h>
#include <stdlib.h>
#include <stddef.h>

typedef struct Manager Manager;
typedef struct {
  uint64_t tag;
  int64_t id;
} Lease;
typedef struct {
  uint64_t tag;
  Lease *target, *key;
  Manager *owner;
  void (*release)(void *);
  void *token;
  uint64_t bytes;
} Obligation;
typedef struct {
  Lease resource;
  Obligation entries[3];
} Lot;
struct Manager {
  void (*release)(void *);
  uint64_t bytes;
  Obligation **first, **keyed, **end;
};

_Static_assert(sizeof(Lot) == 184 && sizeof(Obligation) == 56 &&
               offsetof(Manager,end) == 32, "expected a 64-bit ABI");
int64_t exercise(Manager *, Lot *, int64_t);
