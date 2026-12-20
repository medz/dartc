#include "nodes.h"
#include <stddef.h>

int64_t build_and_sum(Node *start, Node *end, int64_t length) {
#ifdef PREFLIGHT
  if (length > end - start) return -1;
#endif
  Node *head = NULL;
  for (int64_t i = 1; i <= length; ++i) {
#ifndef PREFLIGHT
    if (start == end) return -1;
#endif
    *start = (Node){1, i, head};
    head = start++;
  }
  int64_t result = 0;
  for (Node *p = head; p; p = p->next) result += p->value;
  return result;
}
