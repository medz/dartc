#include "library.h"

int shared_table[] = {10, 20, 30, 40};
static int calls;

int from_other(int x) { return x + shared_table[x & 3] + ++calls; }
