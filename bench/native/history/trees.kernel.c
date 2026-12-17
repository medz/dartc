#include "tree.h"

Tree *make(int64_t depth, Tree **cursor) {
  Tree *left = 0, *right = 0;
  if (depth != 0) {
    left = make(depth - 1, cursor);
    right = make(depth - 1, cursor);
  }
  Tree *p = (*cursor)++;
  *p = (Tree){1, left, right};
  return p;
}

int64_t count(const Tree *tree) {
  const Tree *left = tree->left, *right = tree->right;
  if (!left || !right) return 1;
  return 1 + count(left) + count(right);
}
