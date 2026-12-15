# Mixed object calls

Use the [original caller](../test/crossing/objects.dart) and the
[two-million-iteration variant](linux.md#measurements) to separate repeated
crossings from startup. The [shared heap runner](heap.md#native-comparisons)
builds the program on each native host. The existing compiler builds the
loop. The API contract requires SSA bodies for `area`, `side`, `larger`,
`second` and `link`. Their C and assembly counterparts below have external
linkage and a separate caller. `linkObjects` also receives the root state
that Dart keeps in the isolate register. The caller reads back the store.
Both controls keep tag dispatch, nullable links, multiplication, comparison,
the mark check and the conditional push. Inspect the linked kernel and
calls in `otool -tv` or `objdump -d` after compiling without LTO.

The caller holds `kept` and the list in roots. An extra argument protects
a shape or link while the next object is allocated. It can point to the
actual object across a collection because the heap never moves. List
segments die every 100 iterations. The C caller can name these roots
directly. Dart discovers them in the stack map. Both use a bounded bump
allocator, young and full tracing, line reuse and a remembered set. Marking
the refill cold lets the C compiler inline the ordinary allocation. The
identity check on the same pointer can fold. The temporary box need not
escape in either program. All numbers fit in signed 64 bits.

Extract the named files into an empty directory. For 20,000 iterations
replace `2000000` by `20000` in the caller. Expect `616686296` there and
`5981868600296` for 2,000,000. Run both with identical inputs.

```sh
arch=arm64  # x64 on Linux x86-64
clang -O2 -g0 -fwrapv caller.c kernel.c -o c
clang -O2 -g0 -fwrapv caller.c "$arch.S" -o assembly
clang -O2 -g0 clock.c -o clock
./clock ./c
./clock ./assembly
```

The native clock uses the Linux comparison's interval from fork through
wait4. It reports nanoseconds, peak resident bytes, user and system CPU
microseconds and minor faults on stderr, preserving stdout and the exit
status of the program. A process that exits abnormally
fails the measurement. This excludes the Dart harness's own work to start
the timer. A batch keeps the parent alive across rotations. Every child
still gets a fresh fork, exec and wait4, and writes its own complete
answer. The parent emits a NUL separator after each timed interval. Use
identical timing for every member of a rotation. In a batch the absolute
executable paths precede `--`. All arguments after it are passed to each
child unchanged, including empty strings and further `--` arguments.

```c clock.c
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static int measure(char **argv) {
  int status;
  struct rusage use;
  int64_t start = now();
  pid_t child = fork();
  if (child == -1) return 1;
  if (!child) {
    execv(argv[0], argv);
    _exit(127);
  }
  if (wait4(child, &status, 0, &use) != child) return 1;
  int64_t elapsed = now() - start;
  if (!WIFEXITED(status)) return 1;
  long bytes = use.ru_maxrss;
#ifdef __linux__
  bytes *= 1024;
#endif
  fprintf(stderr, "\ndartc-time %lld %ld %lld %lld %ld\n",
      (long long)elapsed, bytes,
      use.ru_utime.tv_sec * 1000000LL + use.ru_utime.tv_usec,
      use.ru_stime.tv_sec * 1000000LL + use.ru_stime.tv_usec, use.ru_minflt);
  return WEXITSTATUS(status);
}

int main(int argc, char **argv) {
  if (argc < 2) return 64;
  if (strcmp(argv[1], "--batch")) return measure(argv + 1);
  int end = 2;
  while (end < argc && strcmp(argv[end], "--")) ++end;
  if (end == 2 || end == argc) return 64;
  for (int i = 2; i < end; ++i) {
    argv[end] = argv[i];
    int status = measure(argv + end);
    if (status) return status;
    if (write(STDOUT_FILENO, "", 1) != 1) return 1;
  }
  return 0;
}
```

```c objects.h
#include <stdint.h>
typedef struct Obj Obj;
typedef union { Obj *next; int64_t h; } Tail;
struct Obj { int64_t tag, value; Tail tail[]; };
enum { RECT = 1, SQUARE, NODE, QUIET, LOUD, LINK };
typedef struct {
  uint8_t *base, *marks;
  Obj **top;
} Roots;

int64_t area(Obj *);
int64_t side(Obj *);
Obj *larger(Obj *, Obj *);
int64_t second(Obj *);
int64_t linkObjects(Obj *, Obj *, Roots *);
```

```c caller.c
#include "objects.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
enum { chunk = 65536, line = 128, granule = 16 };
static const size_t reserve = (size_t)1 << 33;
static Roots heap;
static Obj **bottom, *kept, *list;
static uint8_t *lines, *cursor, *limit, *end;
static size_t occupied, spent, budget = chunk, threshold;

static uint8_t *mark(Obj *o) {
  return heap.marks + ((uint8_t *)o - heap.base) / granule;
}
static void visit(Obj *o) {
  if (o && !*mark(o)) { *mark(o) = 1; *heap.top++ = o; }
}
static void hole(uint8_t *p) {
  while (p < end && lines[(heap.base - p) / line]) p += line;
  cursor = p;
  while (p < end && !lines[(heap.base - p) / line]) p += line;
  limit = p;
  spent += limit - cursor;
}
static void collect(Obj *local) {
  size_t extent = end - heap.base;
  threshold = threshold <= spent / 8 ? 0 : threshold - spent / 8;
  spent = 0;
  int full = occupied >= threshold;
  if (full) {
    memset(heap.marks - extent / line, 0, extent / line + extent / granule);
    occupied = 0;
    heap.top = bottom;
  }
  visit(kept);
  visit(list);
  visit(local);
  while (heap.top != bottom) {
    Obj *o = *--heap.top;
    if (*mark(o) == 2) *mark(o) = 1;
    else {
      size_t bytes = o->tag == SQUARE || o->tag == LOUD ? 16 : 24;
      occupied += bytes;
      size_t index = (uint8_t *)o - heap.base;
      *(lines - index / line) = 1;
      *(lines - (index + bytes - 1) / line) = 1;
    }
    if (o->tag == LINK || o->tag == NODE) visit(o->tail->next);
  }
  if (full) threshold = 2 * occupied;
  size_t cap = occupied / granule + 8 * chunk;
  budget += 8 * occupied;
  if (budget > cap) budget = cap;
  size_t need = (occupied + budget + chunk - 1) / chunk * chunk;
  if (need > reserve) need = reserve;
  if (need > extent) end = heap.base + need;
  hole(heap.base);
}
__attribute__((cold)) static void refill(Obj *local, size_t n) {
  int collected = 0;
  while ((size_t)(limit - cursor) < n) {
    if (limit < end) hole(limit);
    else if (!collected && spent >= budget) {
      collect(local);
      collected = 1;
    } else {
      if ((size_t)(end - heap.base) >= reserve) abort();
      cursor = end;
      spent += chunk;
      limit = end += chunk;
    }
  }
}
static Obj *make(int tag, Obj *local) {
  size_t n = tag == SQUARE || tag == LOUD ? 16 : 24;
  if ((size_t)(limit - cursor) < n) refill(local, n);
  Obj *o = (Obj *)cursor;
  cursor += n;
  o->tag = tag;
  o->value = 0;
  if (n > 16) o->tail->next = 0;
  return o;
}
static Obj quiet = { QUIET, 0 };
typedef struct { Obj *tone; } Box;
static int64_t level(Box b) { return b.tone->tag == QUIET ? 1 : 3; }
static uintptr_t identity(Obj *o) { return (uintptr_t)o; }
int main(void) {
  heap.base = mmap(NULL, 2 * reserve + reserve / line + reserve / granule,
      PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (heap.base == MAP_FAILED) return 1;
  cursor = heap.base;
  limit = end = heap.base + chunk;
  spent = chunk;
  heap.marks = heap.base + reserve + reserve / line;
  lines = heap.marks - 1;
  heap.top = bottom = (Obj **)(heap.marks + reserve / granule);
  kept = make(RECT, NULL);
  kept->value = 5;
  kept->tail->h = 7;
  int64_t total = identity(kept) == identity(kept) ? 0 : 1;
  for (int64_t i = 0; i < 2000000; ++i) {
    Obj *shape;
    if (!(i & 1)) {
      shape = make(RECT, NULL);
      shape->value = i % 50;
      shape->tail->h = 3;
    } else {
      shape = make(SQUARE, NULL);
      shape->value = i % 40;
    }
    total += area(shape);
    if (shape->tag == SQUARE) total += side(shape);
    Obj *other = make(RECT, shape);
    other->value = 2;
    other->tail->h = i % 60;
    total += area(larger(shape, other));
    total += area(larger(kept, shape));
    if (i % 100 == 0) list = NULL;
    Obj *node = make(NODE, NULL);
    node->value = i;
    node->tail->next = list;
    list = node;
    total += second(node);
    total += level((Box){i % 3 == 0 ? &quiet : make(LOUD, NULL)});
    Obj *from = make(LINK, NULL);
    from->value = i;
    Obj *to = make(LINK, from);
    to->value = i + 1;
    total += linkObjects(from, to, &heap);
    if (!from->tail->next) return 1;
    total += from->tail->next->value;
  }
  printf("%lld\n", (long long)total);
  return 0;
}
```

```c kernel.c
#include "objects.h"

int64_t area(Obj *s) {
  return s->value * (s->tag == RECT ? s->tail->h : s->value);
}
int64_t side(Obj *s) { return s->value; }
Obj *larger(Obj *a, Obj *b) { return area(a) < area(b) ? b : a; }
int64_t second(Obj *n) {
  Obj *next = n->tail->next;
  return next ? next->value : -1;
}
int64_t linkObjects(Obj *a, Obj *b, Roots *heap) {
  a->tail->next = b;
  uint8_t *mark = heap->marks + ((uint8_t *)a - heap->base) / 16;
  if (*mark == 1) {
    *mark = 2;
    *heap->top++ = a;
  }
  return a->value;
}
```

```asm arm64.S
#ifdef __APPLE__
#define NAME(sym) _##sym
#else
#define NAME(sym) sym
#endif
.text
.p2align 2
.globl NAME(area)
NAME(area):
    ldp x1, x2, [x0]
    cmp x1, #1
    b.ne 1f
    ldr x1, [x0, #16]
    mul x0, x1, x2
    ret
1:  mul x0, x2, x2
    ret

.globl NAME(side)
NAME(side):
    ldr x0, [x0, #8]
    ret

.globl NAME(larger)
NAME(larger):
    ldp x2, x3, [x0]
    ldp x4, x5, [x1]
    cmp x2, #1
    b.ne 1f
    ldr x2, [x0, #16]
    b 2f
1:  mov x2, x3
2:  mul x2, x2, x3
    cmp x4, #1
    b.ne 3f
    ldr x4, [x1, #16]
    b 4f
3:  mov x4, x5
4:  mul x4, x4, x5
    cmp x2, x4
    csel x0, x1, x0, lt
    ret

.globl NAME(second)
NAME(second):
    ldr x1, [x0, #16]
    cbz x1, 1f
    ldr x0, [x1, #8]
    ret
1:  mov x0, #-1
    ret

.globl NAME(linkObjects)
NAME(linkObjects):
    ldp x3, x4, [x2]
    str x1, [x0, #16]
    sub x3, x0, x3
    add x3, x4, x3, lsr #4
    ldrb w4, [x3]
    cmp w4, #1
    b.eq 1f
    ldr x0, [x0, #8]
    ret
1:  ldr x5, [x2, #16]
    mov w4, #2
    strb w4, [x3]
    str x0, [x5], #8
    str x5, [x2, #16]
    ldr x0, [x0, #8]
    ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm x64.S
.text
.p2align 4
.globl area
area:
    mov 8(%rdi), %rax
    cmpq $1, (%rdi)
    jne 1f
    imul 16(%rdi), %rax
    ret
1:  imul %rax, %rax
    ret

.globl side
side:
    mov 8(%rdi), %rax
    ret

.globl larger
larger:
    mov 8(%rdi), %rcx
    mov 8(%rsi), %rdx
    cmpq $1, (%rdi)
    jne 1f
    imul 16(%rdi), %rcx
    jmp 2f
1:  imul %rcx, %rcx
2:  cmpq $1, (%rsi)
    jne 3f
    imul 16(%rsi), %rdx
    jmp 4f
3:  imul %rdx, %rdx
4:  mov %rdi, %rax
    cmp %rdx, %rcx
    cmovl %rsi, %rax
    ret

.globl second
second:
    mov 16(%rdi), %rcx
    test %rcx, %rcx
    je 1f
    mov 8(%rcx), %rax
    ret
1:  mov $-1, %rax
    ret

.globl linkObjects
linkObjects:
    mov %rdi, %rcx
    mov %rsi, 16(%rdi)
    sub (%rdx), %rcx
    shr $4, %rcx
    add 8(%rdx), %rcx
    cmpb $1, (%rcx)
    je 1f
    mov 8(%rdi), %rax
    ret
1:  movb $2, (%rcx)
    mov 16(%rdx), %rcx
    mov %rdi, (%rcx)
    addq $8, 16(%rdx)
    mov 8(%rdi), %rax
    ret
.section .note.GNU-stack,"",@progbits
```
