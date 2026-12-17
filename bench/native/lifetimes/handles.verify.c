#include "handles.h"
#include <stdio.h>

int main(void) {
  Key keys[3] = {{7},{7},{13}}, token = {21};
  int cases = 0;
  for (int n = 0, limit = 1; n <= 7; ++n, limit *= 4) {
    for (int value = 0; value < limit; ++value) {
      for (int k = 0; k < 3; ++k) {
        Binding bindings[8];
        Event entries[8];
        int labels[7];
        for (int i = 0, digits = value; i < n; ++i, digits /= 4) {
          labels[i] = digits % 4;
          Key *key = labels[i] == 3 ? NULL : keys+labels[i];
          bindings[i] = (Binding){key,key ? &token : NULL,i+1 < n ? bindings+i+1 : NULL};
          entries[i] = (Event){key,i+1 < n ? entries+i+1 : NULL,keys,&token};
        }
        Binding *first = lookup(n ? bindings : NULL, keys+k);
        int match = 0;
        while (match < n && labels[match] != k) ++match;
#ifdef REUSE
        if (match == n) {
          for (int i = 0; i < n; ++i) if (labels[i] == 3) match = i;
        }
#endif
        if (first != (match == n ? NULL : bindings+match)) return 1;
        Event *next = detach(n ? entries : NULL, keys+k);
        for (int i = 0; i < n; ++i) {
          if (labels[i] == k) continue;
          if (next != entries+i || next->key != (labels[i] == 3 ? NULL : keys+labels[i]) ||
              next->token != &token || next->target != keys) return 2;
          next = next->next;
        }
        if (next) return 3;
        ++cases;
      }
    }
  }
  for (int n = -257; n <= 257; ++n) {
    int64_t expected = n;
    for (int j = n; j > 0; --j) expected += j;
    for (int j = n-1; j > 0; --j) expected -= j;
    if (respond(n) != expected) return 4;
  }
  printf("%d identity cases, 515 callback cases\n", cases);
  return 0;
}
