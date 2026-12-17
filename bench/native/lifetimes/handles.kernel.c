#include "handles.h"

#ifdef PROPERTIES
Binding *lookup(Binding *node, const Key *key) {
  Binding *empty = NULL;
  for (; node; node = node->next) {
    if (node->key == key) return node;
#ifdef REUSE
    if (!node->key) empty = node;
#endif
  }
  return empty;
}
#else
#ifdef EVENTS
Event *detach(Event *head, const Key *key) {
  Event **p = &head;
  while (*p) {
    Event *entry = *p;
    if (entry->key == key) *p = entry->next;
    else p = &entry->next;
  }
  return head;
}
#endif

int64_t respond(int64_t n) {
  return n + (n > 0 ? n : 0);
}
#endif
