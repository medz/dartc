#include "structures.h"
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>

#define SPACE (UINT64_C(1) << 33)
#define CHUNK 65536
static uint8_t *base;
#if defined(LINKS) && defined(WHOLE)
void refill(Arena *a, size_t bytes) {
  if (bytes > SPACE) abort();
  a->cursor = base;
  a->limit = base+bytes;
}
#else
static uint8_t *end, *lines;
static size_t live, threshold, budget = CHUNK;
static uint8_t epoch = 1;
static void **bottom;
static void *roots[8192];
static void mark(Arena *a, Header *o) {
  if (!o || o->color == epoch) return;
  o->color = epoch;
  o->armed = 1;
  *a->top++ = o;
}

static void cover(Header *o, size_t bytes) {
  size_t p = (uint8_t *)o - base;
  live += bytes;
#ifdef WIDE
  size_t i = p/32, last = (p+bytes-1)/32;
  for (; i <= last; ++i) lines[i/8] |= 1u << (i%8);
#else
  lines[p/256] = lines[(p+bytes-1)/256] = 1;
#endif
}

static void trace(Arena *a, Header *o) {
  int fresh = o->armed;
  o->armed = 1;
#ifdef WIDE
  if (fresh) cover(o, sizeof(Node));
  mark(a, (Header *)((Node *)o)->next);
#else
  switch (o->tag) {
  case NODE:
    if (fresh) cover(o, sizeof(Node));
    mark(a, (Header *)((Node *)o)->next);
    break;
  case PADDED:
    if (fresh) cover(o, sizeof(Padded));
    mark(a, (Header *)((Padded *)o)->next);
    break;
  case FIRST: case SECOND: case CLOSURE:
    if (fresh) cover(o, sizeof(Holder));
    mark(a, ((Holder *)o)->target);
    break;
  default:
    if (fresh) cover(o, o->tag == SQUARE ? 16 : sizeof(Pair));
  }
#endif
}

static size_t occupied(size_t at) {
#ifdef WIDE
  return lines[at/256] & (1u << (at/32%8));
#else
  return lines[at/256];
#endif
}

static void hole(Arena *a, uint8_t *p) {
#ifdef WIDE
  const size_t step = 32;
#else
  const size_t step = 256;
#endif
  while (p != end && occupied(p-base)) p += step;
  a->cursor = p;
  while (p != end && !occupied(p-base)) p += step;
  a->limit = p;
}

static void collect(Arena *a) {
  size_t before = live;
  int full = live >= threshold;
  if (full) {
    epoch = 3 - epoch;
    live = 0;
    a->top = bottom;
    memset(lines, 0, (end-base)/256);
  }
  for (void **r = roots; r != a->roots; r++) mark(a, *r);
  while (a->top != bottom) {
    void *item = *--a->top;
    trace(a, item);
  }
  if (full) threshold = 2*live;
  size_t grant = live > before ? 8*(live-before) : 0;
  if (grant > budget) budget = grant;
  size_t desired = (live + budget + CHUNK - 1)/CHUNK * CHUNK;
  if (desired > SPACE) desired = SPACE;
  if (desired > (size_t)(end-base)) end = base+desired;
  hole(a,base);
}

__attribute__((cold)) void refill(Arena *a, size_t bytes) {
  int collected = 0;
  while ((size_t)(a->limit - a->cursor) < bytes) {
    if (a->limit < end) hole(a, a->limit);
    else if (!collected) {
      collect(a);
      collected = 1;
    } else {
      size_t extra = (bytes + CHUNK - 1)/CHUNK * CHUNK;
      if (extra > SPACE - (size_t)(end-base)) abort();
      a->cursor = end;
      a->limit = end += extra;
    }
  }
}

#endif
#ifdef OBJECTS
#include "observations.h"
#endif
int main(void) {
#if defined(LINKS) && defined(WHOLE)
  const size_t span = SPACE;
#else
  const size_t span = SPACE + SPACE/256 + SPACE/2;
#endif
  base = mmap(NULL, span, PROT_READ | PROT_WRITE,
              MAP_PRIVATE | MAP_ANON, -1, 0);
  if (base == MAP_FAILED) return 1;
#if defined(LINKS) && defined(WHOLE)
  Arena h = {base,base+CHUNK,NULL,NULL};
#else
  end = base+CHUNK;
  lines = base + SPACE;
  bottom = (void **)(lines + SPACE/256);
  Arena h = {base,end,roots,bottom};
#endif
  for (int run=0; run<REPEATS; run++) {
#ifdef WIDE
    Node *kept = build(&h,300);
    *h.roots++ = kept;
    int64_t total = 0;
    for (int i=0; i<8; ++i) total += sum(build(&h,500));
    total += sum(kept);
    --h.roots;
    printf("%" PRId64 "\n",total);
#elif defined(LINKS)
    printf("%" PRId64 "\n",check(build(&h,0),0));
    printf("%" PRId64 "\n",check(build(&h,2733),2733));
    printf("%" PRId64 "\n",sum(padded(&h,2049)));
#else
    int64_t result = repeat(&h,300);
    Node *kept = build(&h,2000);
    *h.roots++ = kept;
    for (int i=0; i<6; i++) result += sum(build(&h,4000));
    result += sum(kept);
    --h.roots;
    result += kinds(&h,3);
    printf("%" PRId64 "\n",result);
#endif
  }
}
