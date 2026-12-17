#include <stdint.h>
typedef struct node {
  uintptr_t tag;
  struct node *left, *right;
} Tree;
#ifdef LAYERS
Tree *make(int64_t depth, Tree *base);
#else
Tree *make(int64_t depth, Tree **cursor);
#endif
int64_t count(const Tree *tree);
