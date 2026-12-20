#include <stdint.h>

// The same three-word reference node as bench/lists.md. The storage
// passed in by the caller is reusable when this function returns.
typedef struct Node {
  uintptr_t tag;
  int64_t value;
  struct Node *next;
} Node;
int64_t build_and_sum(Node *start, Node *end, int64_t length);
