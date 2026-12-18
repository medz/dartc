#include "tree.h"

Tree *make(int64_t depth, Tree *base) {
  int64_t leaves = 1LL << depth;
  for (int64_t i = 0; i < leaves; ++i) base[i] = (Tree){0, 0, 0};
  Tree *p = base + leaves;
  for (int64_t j = 0; j < leaves - 1; ++j) {
    p[j] = (Tree){0, base + 2 * j, base + 2 * j + 1};
  }
  return base + (2 * leaves - 2);
}

int64_t count(const Tree *tree) {
#ifdef FOLD
  int64_t value = 1;
  while ((tree = tree->left)) value = value * 2 + 1;
  return value;
#elif defined(GROUPS)
  const Tree *first = tree->left;
  if (!first) return 1;
  int64_t n = 1;
  do {
    const Tree *a = tree[-1].left, *b = tree[-2].left;
    if (a) first = a;
    if (b) first = b;
    n += 2;
    tree -= 2;
  } while (tree != first);
  return n;
#else
  const Tree *first = tree;
  int64_t n = 0;
  for (;;) {
    if (tree->left) first = tree->left;
    ++n;
    if (tree == first) return n;
    --tree;
  }
#endif
}
