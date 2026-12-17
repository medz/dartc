#include <stdint.h>
#include <stdlib.h>

typedef void (*Release)(void *);
int64_t exercises(Release release, int64_t n, int64_t first);
void closeLease(void *p);
