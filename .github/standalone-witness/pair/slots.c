#include <stdint.h>
#include <stddef.h>

void *map_region(void *,size_t,int,int,int,size_t);
long unmap_region(void *,size_t);

static struct {
  uint64_t mask, reserved;
  unsigned char slot[64][64];
} arena __attribute__((aligned(16)));

void *take(size_t n) {
  if (n <= 64 && arena.mask != UINT64_MAX) {
    const unsigned i = __builtin_ctzll(~arena.mask);
    arena.mask |= arena.mask + 1;
    return arena.slot[i];
  }
  if (n > INTPTR_MAX - 16) return NULL;
  size_t *p = map_region(NULL,n+16,3,0x22,-1,0);
  if ((uintptr_t)p >= (uintptr_t)-4095) return NULL;
  *p = n+16;
  return p+2;
}

void give(void *p) {
  if (!p) return;
  const uintptr_t d = (uintptr_t)p - (uintptr_t)arena.slot;
  if (d < sizeof arena.slot) {
    arena.mask &= ~(UINT64_C(1) << (d/64));
  } else {
    size_t *base = (size_t *)p - 2;
    unmap_region(base,*base);
  }
}
