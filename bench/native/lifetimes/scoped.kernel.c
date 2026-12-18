#include "scoped.h"

// The key and target are the same fresh identity. The two keyed
// obligations are cancelled before the current scope ends.
int64_t exercises(Release release, int64_t n, int64_t first) {
  int64_t total = 0;
  while (n-- > 0) {
    void *a = malloc(32), *b = malloc(48), *token = malloc(16);
    release(a);
    release(b);
    total += first--;
    release(token);
  }
  return total;
}

#ifdef WITNESS
void closeLease(void *p) { free(p); }
#endif
