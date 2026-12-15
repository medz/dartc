# Object construction, retention and traversal

Run the [heap measurements](heap.md#native-comparisons). For each input
compile the caller with `-O2 -g0 -fwrapv`, one of `-DWIDE`, `-DLINKS` or
`-DOBJECTS`, and `-DREPEATS=1` or `-DREPEATS=64`. Link the C kernel or
the target assembly kernel in a separate translation unit. Each repetition
includes all the work of the original program, including output. The long
input keeps a single arena and measures the cost of 63 additional calls.

* [Wide](../test/collection/wide.dart) keeps 300 nodes across eight chains
  of 500. A node stores its seed, all 100 fields and a link. The sum reads
  the seed and fields 0, 57 and 99. Field 57 contains three times the seed.
* [Links](../test/collection/links.dart) checks the empty result and the
  order of 2,733 links. A 64 KiB grant fits 2,730 links. It then traverses
  2,049 padded links with the other field order and includes their extra
  field in the result. Both builders root the tail across each refill.
* [Objects](../test/collection/objects.dart) holds a chain per outer frame
  through recursive calls. The caller also tests identity, dispatch, the
  captured receiver, holder mutations, short-lived points and a 2,000-node
  chain retained across six 4,000-node chains. The first point in an offset
  expression can be scalar. The resulting point is allocated.

Also run both kernels with `-DWHOLE` for Links and Objects. All counts for
these private chains are nonnegative and their extents fit 512 KiB. Request
the full extent once before filling any node. For Links, each chain is
dead at the next reservation and the arena can immediately reuse the
storage. Objects retains the other live chains and all holder barriers.
This second pair keeps the same output, head checks and field writes.

One thread owns the arena. The wide builder keeps pending heads on a
root stack until all allocations finish. Linking proceeds in reverse order,
recording the first store to each previously traced object. The builders
with only index and constant fields can instead fill complete nodes in
ascending order, keeping the tail alive across grants. That includes the
padded nodes and the chains of ordinary nodes in the object program.
The stores through the two holders still require the write barrier. Collecting a young cohort starts from the roots
and those remembered objects. A full trace instead changes the mark color
and rebuilds the occupancy map. The trace uses one byte per 256 bytes of
storage. For the small, densely packed objects a nonempty byte retains
the entire region. For wide objects each bit covers 32 bytes. Both kernels
share the same refill and tracing code. Across a refill the assembly
keeps the arena in x19 or r12 and publishes the live portion of the stack.
It reloads the allocation bounds before retrying.

```c structures.h
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

typedef struct { uint32_t tag; uint8_t armed, color; uint16_t padding; } Header;
enum { NODE=1, PADDED, POINT, SQUARE, RECT, FIRST, SECOND, CLOSURE };

typedef struct Node Node;
struct Node {
  Header h;
#ifdef LINKS
  Node *next;
  int64_t value;
#else
  int64_t value;
#ifdef WIDE
  int64_t field[100];
#endif
  Node *next;
#endif
};
typedef struct Padded Padded;
struct Padded { Header h; int64_t value; Padded *next; int64_t extra; };
typedef struct { Header h; void *target; } Holder;
typedef struct { Header h; int64_t a, b; } Pair;

typedef struct {
  uint8_t *cursor, *limit;
  void **roots, **top;
} Arena;
void refill(Arena *, size_t);

static inline void *reserve(Arena *a, size_t bytes) {
  if ((size_t)(a->limit - a->cursor) < bytes) refill(a, bytes);
  void *result = a->cursor;
  a->cursor += bytes;
  return result;
}
static inline void remember(Arena *a, Header *o) {
  if (o->armed) {
    o->armed = 0;
    *a->top++ = o;
  }
}
Node *build(Arena *, int64_t);
#ifdef LINKS
int64_t check(Node *, int64_t);
Padded *padded(Arena *, int64_t);
int64_t sum(Padded *);
#else
int64_t sum(Node *);
#endif
```

```c structures.c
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
```

```c observations.h
typedef struct { Header h; int64_t value; } Square;
static Header *shape(Arena *h, int square, int64_t w, int64_t b) {
  if (square) {
    Square *p = reserve(h,sizeof(Square));
    *p = (Square){{SQUARE},w};
    return &p->h;
  }
  Pair *p = reserve(h,sizeof(Pair));
  *p = (Pair){{RECT},w,b};
  return &p->h;
}
static int64_t area(Header *s) {
  if (s->tag == SQUARE) {
    int64_t side = ((Square *)s)->value;
    return side*side;
  }
  Pair *r = (Pair *)s;
  return r->a*r->b;
}
static int64_t areas(Arena *h, Header *p, int n) {
  int64_t total = 0;
  for (int i=0;i<n;++i) {
    total += area(p);
    if (p->tag == SQUARE) p = shape(h,1,((Square *)p)->value+1,0);
    else {
      Pair *r = (Pair *)p;
      p = shape(h,0,r->a+1,r->b+1);
    }
  }
  return total+area(p);
}
static Pair *point(Arena *h, int64_t v) {
  Pair *p = reserve(h,sizeof(Pair));
  *p = (Pair){{POINT},v,v};
  return p;
}
static Holder *holder(Arena *h, int kind, void *target) {
  Holder *p = reserve(h,sizeof(Holder));
  *p = (Holder){{kind},target};
  return p;
}
static void attach(Arena *h, Holder *p, Node *item) {
  p->target = item;
  remember(h,&p->h);
}
static int64_t kinds(Arena *h, int n) {
  Holder *first = holder(h,FIRST,NULL);
  *h->roots++ = first;
  Holder *second = holder(h,SECOND,NULL);
  *h->roots++ = second;
  attach(h,first,build(h,n));
  attach(h,second,build(h,n));
  h->roots -= 2;
  Holder *a=n<0?second:first, *b=n<0?first:second;
  return (a->h.tag==FIRST?10:20)+(b->h.tag==FIRST?1:2)
         + sum(first->target)+sum(second->target);
}
static int64_t extra(Arena *h, int n) {
  int64_t value = point(h,n)->b;
  Node *held = build(h,2);
  *h->roots++ = held;
  value += held==build(h,1);
  --h->roots;
  Header *s = shape(h,n<5,n,1);
  *h->roots++ = s;
  Holder *f = holder(h,CLOSURE,s);
  h->roots[-1] = f;
  value += sum(build(h,3));
  value += area(f->target);
  --h->roots;
  if (n>=150) return value+sum(build(h,4));
  value += sum(build(h,3));
  if (n<100) value += sum(build(h,1));
  return value;
}
static int64_t repeat(Arena *h, int n) {
  Node *kept = build(h,100);
  *h->roots++ = kept;
  int64_t value = 0;
  if (n) {
    value = sum(build(h,50));
    value += areas(h,shape(h,n<20,n,2),10);
    value += extra(h,n);
    value += repeat(h,n-1);
    for (int i=10;i>0;i--) value += point(h,i+3)->a;
  }
  --h->roots;
  return value + sum(kept);
}
```

```c structures.kernel.c
#include "structures.h"

#ifndef WIDE
Node *build(Arena *a, int64_t n) {
  Node *next = NULL;
  for (int64_t k=0;k<n;) {
#ifdef WHOLE
    int64_t end = n;
    Node *p = reserve(a,n*sizeof(Node));
#else
    int64_t end = k+65536/sizeof(Node);
    if (end > n) end = n;
    size_t bytes = (end-k)*sizeof(Node);
    if ((size_t)(a->limit-a->cursor) < bytes) {
      *a->roots++ = next;
      refill(a,bytes);
      --a->roots;
    }
    Node *p = (Node *)a->cursor;
    a->cursor += bytes;
#endif
    do {
      *p = (Node){.h.tag=NODE,.next=next,.value=++k};
      next = p++;
    } while (k!=end);
  }
  return next;
}
#ifdef LINKS
int64_t check(Node *p,int64_t n) {
  while (p) {
    if (p->value != n) return -1;
    --n;
    p = p->next;
  }
  return n;
}
Padded *padded(Arena *a, int64_t n) {
  Padded *next = NULL;
  for (int64_t k=0;k<n;) {
#ifdef WHOLE
    int64_t end = n;
    Padded *p = reserve(a,n*sizeof(Padded));
#else
    int64_t end = k+65536/sizeof(Padded);
    if (end > n) end = n;
    size_t bytes = (end-k)*sizeof(Padded);
    if ((size_t)(a->limit-a->cursor) < bytes) {
      *a->roots++ = next;
      refill(a,bytes);
      --a->roots;
    }
    Padded *p = (Padded *)a->cursor;
    a->cursor += bytes;
#endif
    do {
      *p = (Padded){.h.tag=PADDED,.value=++k,.next=next,.extra=7};
      next = p++;
    } while (k!=end);
  }
  return next;
}
int64_t sum(Padded *p) {
  int64_t value = 0;
  for (;p;p=p->next) value+=p->value+p->extra;
  return value;
}
#endif
#else
Node *build(Arena *a, int64_t n) {
  void **start = a->roots;
  for (;n>0;--n) {
    Node *p = reserve(a,sizeof(Node));
    p->h = (Header){NODE};
    p->value = n;
    for (int j=0;j<100;j++) p->field[j]=j;
    p->field[57]=3*n;
    p->next = NULL;
    *a->roots++ = p;
  }
  Node *next = NULL;
  while (a->roots!=start) {
    Node *p = *--a->roots;
    p->next = next;
    remember(a,&p->h);
    next = p;
  }
  return next;
}
#endif
#ifndef LINKS
int64_t sum(Node *p) {
  int64_t value = 0;
  for (;p;p=p->next) {
    value+=p->value;
#ifdef WIDE
    value+=p->field[0]+p->field[57]+p->field[99];
#endif
  }
  return value;
}
#endif
```

```asm structures.arm64.S
#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2

.macro save
  stp x29,x30,[sp,#-64]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  stp x21,x22,[sp,#32]
  stp x23,x24,[sp,#48]
  mov x19,x0
  mov x20,x1
.endm
.macro restore
  ldp x23,x24,[sp,#48]
  ldp x21,x22,[sp,#32]
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#64
  ret
.endm

#ifdef WHOLE
#define Lrefill NAME(refill)
#endif
.globl NAME(build)
NAME(build):
  save
#ifndef WIDE
  mov x21,xzr
  mov x22,xzr
  cbz x20,Ldone
Lpart:
#ifdef WHOLE
  mov x23,x20
  mov x24,x20
#else
  add x23,x22,#2730
  cmp x23,x20
  csel x23,x23,x20,lt
  sub x24,x23,x22
#endif
  add x24,x24,x24,lsl #1
  lsl x24,x24,#3
  ldp x8,x9,[x19]
  add x10,x8,x24
  cmp x10,x9
  b.hi Lmore
Lready:
  str x10,[x19]
  mov x9,#1
Llink:
  add x22,x22,#1
#ifdef LINKS
  stp x9,x21,[x8]
  str x22,[x8,#16]
#else
  stp x9,x22,[x8]
  str x21,[x8,#16]
#endif
  mov x21,x8
  add x8,x8,#24
  cmp x22,x23
  b.ne Llink
#ifndef WHOLE
  cmp x22,x20
  b.ne Lpart
#endif
Ldone:
  mov x0,x21
  restore
Lmore:
  mov x0,x19
  mov x1,x24
  bl Lrefill
  ldr x8,[x19]
  add x10,x8,x24
  b Lready

#ifndef WHOLE
Lrefill:
  stp x29,x30,[sp,#-16]!
  mov x29,sp
  ldr x8,[x19,#16]
  str x21,[x8],#8
  str x8,[x19,#16]
  bl NAME(refill)
  ldr x8,[x19,#16]
  sub x8,x8,#8
  str x8,[x19,#16]
  ldp x29,x30,[sp],#16
  ret
#endif

#ifdef LINKS
.globl NAME(padded)
NAME(padded):
  save
  mov x21,xzr
  mov x22,xzr
  cbz x20,Lreturn
Lpadding:
#ifdef WHOLE
  mov x23,x20
  mov x24,x20
#else
  add x23,x22,#2048
  cmp x23,x20
  csel x23,x23,x20,lt
  sub x24,x23,x22
#endif
  lsl x24,x24,#5
  ldp x8,x9,[x19]
  add x10,x8,x24
  cmp x10,x9
  b.hi Lrequest
Lspace:
  str x10,[x19]
  mov x11,#2
  mov x12,#7
Lpadded:
  add x22,x22,#1
  stp x11,x22,[x8]
  stp x21,x12,[x8,#16]
  mov x21,x8
  add x8,x8,#32
  cmp x22,x23
  b.ne Lpadded
#ifndef WHOLE
  cmp x22,x20
  b.ne Lpadding
#endif
Lreturn:
  mov x0,x21
  restore
Lrequest:
  mov x0,x19
  mov x1,x24
  bl Lrefill
  ldr x8,[x19]
  add x10,x8,x24
  b Lspace

.globl NAME(check)
NAME(check):
  cbz x0,Lcount
Lcheck:
  ldp x0,x2,[x0,#8]
  cmp x2,x1
  b.ne Lbad
  sub x1,x1,#1
  cbnz x0,Lcheck
Lcount:
  mov x0,x1
  ret
Lbad:
  mov x0,#-1
  ret

.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x3,[x0,#8]
  ldr x4,[x0,#24]
  add x1,x1,x2
  mov x0,x3
  add x1,x1,x4
  cbnz x0,Ladd
#else
.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x0,[x0,#8]
  add x1,x1,x2
  cbnz x0,Ladd
#endif
#else
#define WIDTH 824
#define LAST 816
#ifdef __APPLE__
  adrp x24,Lfields@PAGE
  add x24,x24,Lfields@PAGEOFF
#else
  adrp x24,Lfields
  add x24,x24,:lo12:Lfields
#endif

  ldr x21,[x19,#16]
  mov x22,x21
  ldp x8,x9,[x19]
  cbz x20,Lempty
Lmake:
  add x10,x8,#WIDTH
  cmp x10,x9
  b.hi Lextend
Lfill:
  mov x11,#1
  stp x11,x20,[x8]
  add x11,x8,#16
  mov x12,x24
  .rept 25
  ldp q0,q1,[x12],#32
  stp q0,q1,[x11],#32
  .endr
  add x11,x20,x20,lsl #1
  str x11,[x8,#472]
  str xzr,[x8,#LAST]
  str x8,[x22],#8
  mov x8,x10
  subs x20,x20,#1
  b.ne Lmake
  str x8,[x19]
  str x21,[x19,#16]
  ldr x10,[x19,#24]
  mov x0,xzr
Lconnect:
  ldr x8,[x22,#-8]!
  ldrb w9,[x8,#4]
  str x0,[x8,#LAST]
  mov x0,x8
  cbnz w9,Lrecord
Lnext:
  cmp x22,x21
  b.ne Lconnect
  str x10,[x19,#24]
  restore
Lrecord:
  strb wzr,[x8,#4]
  str x8,[x10],#8
  b Lnext
Lextend:
  str x8,[x19]
  str x22,[x19,#16]
  mov x0,x19
  mov x1,#WIDTH
  bl NAME(refill)
  ldp x8,x9,[x19]
  add x10,x8,#WIDTH
  b Lfill
Lempty:
  mov x0,xzr
  restore

.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x3,[x0,#8]
  ldr x4,[x0,#472]
  ldr x5,[x0,#808]
  ldr x0,[x0,#816]
  add x2,x2,x3
  add x4,x4,x5
  add x1,x1,x4
  add x1,x1,x2
  cbnz x0,Ladd
#endif
Lresult:
  mov x0,x1
  ret
#ifdef WIDE
#ifdef __APPLE__
.const
#else
.section .rodata
#endif
.p2align 4
Lfields:
.set number,0
.rept 100
  .quad number
  .set number,number+1
.endr
#endif
#ifdef __linux__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm structures.x64.S
.intel_syntax noprefix
.text
.p2align 4
.macro save
  push rbx
  push r12
  push r13
  push r14
  push r15
  mov r12,rdi
  mov r13,rsi
.endm
.macro restore
  pop r15
  pop r14
  pop r13
  pop r12
  pop rbx
  ret
.endm
.macro more
#ifdef WHOLE
  mov rdi,r12
  call refill
#else
  mov rdx,[r12+16]
  mov [rdx],r14
  add rdx,8
  mov [r12+16],rdx
  mov rdi,r12
  call refill
  sub QWORD PTR [r12+16],8
#endif
.endm

.globl build
build:
  save
#ifndef WIDE
  xor r14d,r14d
  xor r15d,r15d
  test r13,r13
  jz .Ldone
.Lpart:
#ifdef WHOLE
  mov rbx,r13
  mov rsi,r13
#else
  lea rbx,[r15+2730]
  cmp rbx,r13
  cmovg rbx,r13
  mov rsi,rbx
  sub rsi,r15
#endif
  imul rsi,rsi,24
  mov rax,[r12]
  lea rcx,[rax+rsi]
  cmp rcx,[r12+8]
  ja .Lrequest
.Lready:
  mov [r12],rcx
.Llink:
  inc r15
  mov QWORD PTR [rax],1
#ifdef LINKS
  mov [rax+8],r14
  mov [rax+16],r15
#else
  mov [rax+8],r15
  mov [rax+16],r14
#endif
  mov r14,rax
  add rax,24
  cmp r15,rbx
  jne .Llink
#ifndef WHOLE
  cmp r15,r13
  jne .Lpart
#endif
.Ldone:
  mov rax,r14
  restore
.Lrequest:
  more
  jmp .Lpart

#ifdef LINKS
.globl padded
padded:
  save
  xor r14d,r14d
  xor r15d,r15d
  test r13,r13
  jz .Lreturn
.Lparts:
#ifdef WHOLE
  mov rbx,r13
  mov rsi,r13
#else
  lea rbx,[r15+2048]
  cmp rbx,r13
  cmovg rbx,r13
  mov rsi,rbx
  sub rsi,r15
#endif
  shl rsi,5
  mov rax,[r12]
  lea rcx,[rax+rsi]
  cmp rcx,[r12+8]
  ja .LpadMore
  mov [r12],rcx
.Lpad:
  inc r15
  mov QWORD PTR [rax],2
  mov [rax+8],r15
  mov [rax+16],r14
  mov QWORD PTR [rax+24],7
  mov r14,rax
  add rax,32
  cmp r15,rbx
  jne .Lpad
#ifndef WHOLE
  cmp r15,r13
  jne .Lparts
#endif
.Lreturn:
  mov rax,r14
  restore
.LpadMore:
  more
  jmp .Lparts

.globl check
check:
  test rdi,rdi
  je .Lcount
.Lcheck:
  cmp [rdi+16],rsi
  jne .Lbad
  dec rsi
  mov rdi,[rdi+8]
  test rdi,rdi
  jne .Lcheck
.Lcount:
  mov rax,rsi
  ret
.Lbad:
  mov rax,-1
  ret

.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  add rax,[rdi+24]
  mov rdi,[rdi+16]
#else
.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  mov rdi,[rdi+16]
#endif
#else
#define WIDTH 824
#define LAST 816
  lea rbx,[rip+.Lfields]

  mov r14,[r12+16]
  mov r15,r14
  mov rax,[r12]
  mov rdx,[r12+8]
  test r13,r13
  jz .Lempty
.Lmake:
  lea rcx,[rax+WIDTH]
  cmp rcx,rdx
  ja .Lextend
  mov QWORD PTR [rax],1
  mov [rax+8],r13
  xor esi,esi
.LfieldsCopy:
  movdqa xmm0,[rbx+rsi]
  movdqa xmm1,[rbx+rsi+16]
  movdqu [rax+rsi+16],xmm0
  movdqu [rax+rsi+32],xmm1
  add esi,32
  cmp esi,800
  jne .LfieldsCopy
  lea rsi,[r13+r13*2]
  mov [rax+472],rsi
  mov QWORD PTR [rax+LAST],0
  mov [r15],rax
  add r15,8
  mov rax,rcx
  dec r13
  jne .Lmake
  mov [r12],rax
  mov [r12+16],r14
  mov rdx,[r12+24]
  xor eax,eax
.Lconnect:
  sub r15,8
  mov rcx,[r15]
  mov [rcx+LAST],rax
  mov rax,rcx
  cmp BYTE PTR [rcx+4],0
  jne .Lrecord
.Lnext:
  cmp r15,r14
  jne .Lconnect
  mov [r12+24],rdx
  restore
.Lrecord:
  mov BYTE PTR [rcx+4],0
  mov [rdx],rcx
  add rdx,8
  jmp .Lnext
.Lextend:
  mov [r12],rax
  mov [r12+16],r15
  mov rdi,r12
  mov esi,WIDTH
  call refill
  mov rax,[r12]
  mov rdx,[r12+8]
  jmp .Lmake
.Lempty:
  xor eax,eax
  restore

.globl sum
sum:
  xor eax,eax
  test rdi,rdi
  jz .Lresult
.Ladd:
  add rax,[rdi+8]
  add rax,[rdi+16]
  add rax,[rdi+472]
  add rax,[rdi+808]
  mov rdi,[rdi+LAST]
#endif
  test rdi,rdi
  jne .Ladd
.Lresult:
  ret
#ifdef WIDE
.section .rodata
.p2align 4
.Lfields:
.set number,0
.rept 100
  .quad number
  .set number,number+1
.endr
#endif
.section .note.GNU-stack,"",@progbits
```
