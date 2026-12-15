# Native resource lifetimes

[The local scope](../test/collection/leases.dart) uses two keyed
registrations and a separate unkeyed one. Detach cancels only the two
matching the target. [The outer scope](../test/collection/anchors.dart)
holds another allocation with its own live key through the final print.
Both run a single exercise with id 19, two scalar sums whose difference
is 6 and a further loop over ids from n − 1 through 0. The value printed
is 19 + 6 + 6 + n(n − 1)/2. The inputs are 19, 8192 and 32768.

[The runner](../tool/heap_lifetimes.dart) compiles the same caller
against either kernel for each target and measures whole processes.
All kernels make three distinct malloc calls per exercise, each with
the original size. No exercise receives a previous token. The owner invokes
the matching free function once for each token. WITNESS adds the long
lived key. The parallel probe uses an additional argument for the
longer scalar work. Native operations stay on the owner.

## Release on leaving the scope

A fresh identity cannot match any earlier key. Knowing its whole lifetime
lets the caller cancel the two keyed obligations statically and discharge
the remaining one as soon as the scope ends. The function pointer comes
from a separate translation unit, so the optimizer cannot discard a
malloc/free pair on the basis of a missing data access.

```c scoped.h
#include <stdint.h>
#include <stdlib.h>

typedef void (*Release)(void *);
int64_t exercises(Release release, int64_t n, int64_t first);
void closeLease(void *p);
```

```c scoped.caller.c
#include "scoped.h"
#include <stdio.h>

static int64_t sum(int64_t n) {
  int64_t total = 0;
  while (n > 0) total += n--;
  return total;
}

int main(int argc, char **argv) {
#ifdef WITNESS
  void *kept = malloc(32);
#endif
  int64_t total = exercises(free, 1, 19);
  int64_t n = argc == 2 ? 60000000 : 6;
  total += n + (sum(n) - sum(n-1));
  total += exercises(free, REPEATS, REPEATS-1);
  printf("%lld\n", (long long)total);
#ifdef WITNESS
  closeLease(kept);
#endif
  return 0;
}
```

```c scoped.kernel.c
#include "scoped.h"

// The key and target are the same fresh identity. The two keyed
// obligations are cancelled before the current scope ends.
int64_t exercises(Release release, int64_t n, int64_t first) {
  int64_t total = 0;
  while (n-- > 0) {
    void *a = malloc(32), *b = malloc(48), *token = malloc(16);
    release(a);
    release(b);
    total += first--;
    release(token);
  }
  return total;
}

#ifdef WITNESS
void closeLease(void *p) { free(p); }
#endif
```

```asm scoped.arm64.S
#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2
#ifdef WITNESS
.globl NAME(closeLease)
NAME(closeLease):
  b NAME(free)
#endif
.globl NAME(exercises)
NAME(exercises):
  stp x29, x30, [sp, #-80]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  str x25, [sp, #64]
  mov x19, x0
  mov x20, x1
  mov x21, x2
  mov x22, #0
  cmp x20, #0
  b.le 2f
1:
  mov x0, #32
  bl NAME(malloc)
  mov x23, x0
  mov x0, #48
  bl NAME(malloc)
  mov x24, x0
  mov x0, #16
  bl NAME(malloc)
  mov x25, x0
  mov x0, x23
  blr x19
  mov x0, x24
  blr x19
  add x22, x22, x21
  sub x21, x21, #1
  mov x0, x25
  blr x19
  subs x20, x20, #1
  b.ne 1b
2:
  mov x0, x22
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x23, x24, [sp, #48]
  ldr x25, [sp, #64]
  ldp x29, x30, [sp], #80
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm scoped.x64.S
.text
#ifdef WITNESS
.globl closeLease
.type closeLease,@function
closeLease:
  jmp free@PLT
.size closeLease,.-closeLease
#endif
.globl exercises
.type exercises,@function
exercises:
  pushq %rbx
  pushq %rbp
  pushq %r12
  pushq %r13
  pushq %r14
  pushq %r15
  pushq %rdi
  movq %rsi, %r12
  movq %rdx, %r13
  xorl %ebx, %ebx
  testq %r12, %r12
  jle 2f
1:
  movl $32, %edi
  call malloc@PLT
  movq %rax, %r14
  movl $48, %edi
  call malloc@PLT
  movq %rax, %r15
  movl $16, %edi
  call malloc@PLT
  movq %rax, %rbp
  movq %r14, %rdi
  call *(%rsp)
  movq %r15, %rdi
  call *(%rsp)
  addq %r13, %rbx
  decq %r13
  movq %rbp, %rdi
  call *(%rsp)
  decq %r12
  jne 1b
2:
  movq %rbx, %rax
  addq $8, %rsp
  popq %r15
  popq %r14
  popq %r13
  popq %r12
  popq %rbp
  popq %rbx
  ret
.size exercises,.-exercises
.section .note.GNU-stack,"",@progbits
```

## Release from a registry

The other control keeps an entry for every obligation. It tracks the
external charge, compacting the live registrations on detach, and groups
dead targets for release at refill or shutdown. Live roots never occur
outside the registry and the active exercise, with one additional root
if WITNESS is set. Each of the three entries and the target are born
together. The first group fits in 64 KiB, subsequent groups in 512 KiB.
The outer key must survive every refill. Both controls end with no
outstanding charges or native allocations.

```c leases.h
#include <stdint.h>
#include <stdlib.h>
#include <stddef.h>

typedef struct Manager Manager;
typedef struct {
  uint64_t tag;
  int64_t id;
} Lease;
typedef struct {
  uint64_t tag;
  Lease *target, *key;
  Manager *owner;
  void (*release)(void *);
  void *token;
  uint64_t bytes;
} Obligation;
typedef struct {
  Lease resource;
  Obligation entries[3];
} Lot;
struct Manager {
  void (*release)(void *);
  uint64_t bytes;
  Obligation **first, **keyed, **end;
};

_Static_assert(sizeof(Lot) == 184 && sizeof(Obligation) == 56 &&
               offsetof(Manager,end) == 32, "expected a 64-bit ABI");
int64_t exercise(Manager *, Lot *, int64_t);
```

```c leases.caller.c
#include "leases.h"
#include <stdio.h>
#include <sys/mman.h>

// A group is dead when the last exercise returns. No Dart object or
// native pointer in a group is needed by any later exercise.
enum { initial = 65536 / sizeof(Lot), capacity = 8 * 65536 / sizeof(Lot) };
typedef struct { Lot objects[capacity]; Obligation *roots[capacity+3]; } Arena;

static void collect(Manager *m, Lease *live) {
  Obligation **out = m->first;
  for (Obligation **p = m->first; p != m->end; ++p) {
    Obligation *e = *p;
#ifdef WITNESS
    if (e->target == live) {
      *out++ = e;
      continue;
    }
#endif
    void (*release)(void *) = e->release;
    e->release = NULL;
    e->target = NULL;
    m->bytes -= e->bytes;
    e->bytes = 0;
    release(e->token);
  }
  m->keyed = m->first;
  m->end = out;
}

static int64_t sum(int64_t n) {
  int64_t total = 0;
  while (n > 0) total += n--;
  return total;
}

int main(int argc, char **argv) {
  Arena *a = mmap(NULL, sizeof(Arena), PROT_READ | PROT_WRITE,
                  MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (a == MAP_FAILED) abort();
  Manager manager = {free, 0, a->roots, a->roots, a->roots};
  Lease *live = NULL;
#ifdef WITNESS
  Lease witness = {1, 19};
  live = &witness;
  Obligation kept = {2, live, live, &manager, free, malloc(32), 32};
  *manager.end++ = &kept;
  manager.bytes += kept.bytes;
#endif
  Lot *slot = a->objects, *limit = slot + initial;
  int64_t total = exercise(&manager, slot++, 19);
  int64_t n = argc == 2 ? 60000000 : 6;
  total += n + (sum(n) - sum(n-1));
  for (int64_t i = REPEATS; i > 0; --i) {
    if (slot == limit) {
      collect(&manager, live);
      slot = a->objects;
      limit = slot + capacity;
    }
    total += exercise(&manager, slot++, i-1);
  }
#ifdef WITNESS
  total += witness.id - 19;
#endif
  printf("%lld\n", (long long)total);
  collect(&manager, NULL);
  return manager.bytes != 0;
}
```

```c leases.kernel.c
#include "leases.h"

static void publish(Manager *m, Lease *target, Lease *key, Obligation *e,
                    void *token, uint64_t bytes) {
  *e = (Obligation){2, target, key, m, m->release, token, bytes};
  *m->end++ = e;
  m->bytes += bytes;
}

static void detach(Manager *m, Lease *key) {
  Obligation **out = m->keyed, **boundary = out;
  for (Obligation **at = out; at != m->end; ++at) {
    Obligation *e = *at;
    if (e->key == key && e->owner == m) {
      m->bytes -= e->bytes;
      e->release = NULL;
      e->target = NULL;
      e->bytes = 0;
    } else if (e->key) {
      *out++ = e;
    } else {
      *out++ = *boundary;
      *boundary++ = e;
    }
  }
  m->end = out;
  m->keyed = boundary;
}

int64_t exercise(Manager *m, Lot *lot, int64_t id) {
  Lease *lease = &lot->resource;
  *lease = (Lease){1, id};
  void *first = malloc(32), *second = malloc(48);
  publish(m, lease, lease, &lot->entries[0], first, 32);
  publish(m, lease, NULL,  &lot->entries[1], malloc(16), 16);
  publish(m, lease, lease, &lot->entries[2], second, 48);
  detach(m, lease);
  free(first);
  free(second);
  return lease->id;
}
```

```asm leases.arm64.S
#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2
.globl NAME(exercise)
NAME(exercise):
  stp x29, x30, [sp, #-64]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  mov x19, x0
  mov x20, x1
  mov x3, #1
  stp x3, x2, [x20]
  mov x0, #32
  bl NAME(malloc)
  mov x21, x0
  mov x0, #48
  bl NAME(malloc)
  mov x22, x0
  ldp x23, x24, [x19]
  mov x8, #2
  mov x9, #32
  stp x8, x20, [x20, #16]
  stp x20, x19, [x20, #32]
  stp x23, x21, [x20, #48]
  str x9, [x20, #64]
  ldr x10, [x19, #32]
  add x11, x20, #16
  str x11, [x10], #8
  str x10, [x19, #32]
  add x24, x24, #32
  str x24, [x19, #8]
  mov x0, #16
  bl NAME(malloc)
  mov x8, #2
  mov x9, #16
  stp x8, x20, [x20, #72]
  stp xzr, x19, [x20, #88]
  stp x23, x0, [x20, #104]
  str x9, [x20, #120]
  mov x9, #48
  stp x8, x20, [x20, #128]
  stp x20, x19, [x20, #144]
  stp x23, x22, [x20, #160]
  str x9, [x20, #176]
  add x24, x24, #64
  ldp x10, x11, [x19, #24]
  add x8, x20, #72
  add x9, x20, #128
  stp x8, x9, [x11], #16
  mov x12, x10
  mov x13, x10
1:
  ldr x8, [x12], #8
  ldp x9, x14, [x8, #16]
  cmp x9, x20
  ccmp x14, x19, #0, eq
  b.ne 3f
  ldr x15, [x8, #48]
  str xzr, [x8, #8]
  str xzr, [x8, #32]
  str xzr, [x8, #48]
  sub x24, x24, x15
2:
  cmp x12, x11
  b.ne 1b
  str x24, [x19, #8]
  stp x10, x13, [x19, #24]
  mov x0, x21
  bl NAME(free)
  mov x0, x22
  bl NAME(free)
  ldr x0, [x20, #8]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #64
  ret
3:
  cbnz x9, 4f
  ldr x15, [x10]
  str x15, [x13], #8
  str x8, [x10], #8
  b 2b
4:
  str x8, [x13], #8
  b 2b
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm leases.x64.S
.text
.globl exercise
.type exercise,@function
exercise:
  pushq %rbx
  pushq %r12
  pushq %r13
  pushq %r14
  pushq %r15
  movq %rdi, %rbx
  movq %rsi, %r12
  movq $1, (%r12)
  movq %rdx, 8(%r12)
  movl $32, %edi
  call malloc@PLT
  movq %rax, %r13
  movl $48, %edi
  call malloc@PLT
  movq %rax, %r14
  movq (%rbx), %r15
  movq $2, 16(%r12)
  movq %r12, 24(%r12)
  movq %r12, 32(%r12)
  movq %rbx, 40(%r12)
  movq %r15, 48(%r12)
  movq %r13, 56(%r12)
  movq $32, 64(%r12)
  leaq 16(%r12), %rax
  movq 32(%rbx), %rdx
  movq %rax, (%rdx)
  addq $8, %rdx
  movq %rdx, 32(%rbx)
  addq $32, 8(%rbx)
  movl $16, %edi
  call malloc@PLT
  movq $2, 72(%r12)
  movq %r12, 80(%r12)
  movq $0, 88(%r12)
  movq %rbx, 96(%r12)
  movq %r15, 104(%r12)
  movq %rax, 112(%r12)
  movq $16, 120(%r12)
  movq $2, 128(%r12)
  movq %r12, 136(%r12)
  movq %r12, 144(%r12)
  movq %rbx, 152(%r12)
  movq %r15, 160(%r12)
  movq %r14, 168(%r12)
  movq $48, 176(%r12)
  movq 32(%rbx), %r9
  leaq 72(%r12), %rax
  leaq 128(%r12), %rdx
  movq %rax, (%r9)
  movq %rdx, 8(%r9)
  addq $16, %r9
  movq 8(%rbx), %rdx
  addq $64, %rdx
  movq 24(%rbx), %r8
  movq %r8, %r10
  movq %r8, %r11
1:
  movq (%r10), %rdi
  addq $8, %r10
  movq 16(%rdi), %rsi
  cmpq %rsi, %r12
  jne 3f
  cmpq %rbx, 24(%rdi)
  jne 4f
  subq 48(%rdi), %rdx
  xorl %eax, %eax
  movq %rax, 8(%rdi)
  movq %rax, 32(%rdi)
  movq %rax, 48(%rdi)
2:
  cmpq %r9, %r10
  jne 1b
  movq %rdx, 8(%rbx)
  movq %r8, 24(%rbx)
  movq %r11, 32(%rbx)
  movq %r13, %rdi
  call free@PLT
  movq %r14, %rdi
  call free@PLT
  movq 8(%r12), %rax
  popq %r15
  popq %r14
  popq %r13
  popq %r12
  popq %rbx
  ret
3:
  testq %rsi, %rsi
  jne 4f
  movq (%r8), %rcx
  movq %rcx, (%r11)
  movq %rdi, (%r8)
  addq $8, %r8
  addq $8, %r11
  jmp 2b
4:
  movq %rdi, (%r11)
  addq $8, %r11
  jmp 2b
.size exercise, .-exercise
.section .note.GNU-stack,"",@progbits
```

## Private identities and Dart callbacks

Each input exercises the original operation once or sums 32768 fresh
instances. The caller runs on one thread. In these three programs no
reference escapes the operation. The reference programs reserve storage
for the distinct identities within each invocation. No edge reaches an
older generation or needs to survive the return. The externally called
kernel in each case is the same for both lengths.

- [The attached properties](../test/collection/properties.dart) keep
  a value through two live keys. Reading the weak reference after the
  mutation gives 41. Replacing and clearing the first binding leaves the
  other key intact. The result is 41 × 10000 + 23 × 100 + 41. Distinct
  addresses with the same id must never match. Both kernels follow the
  current chain through empty slots. The first variant reserves a fresh
  binding on every insertion. REUSE takes the last empty slot on a miss
  and supplies no extra space for the second insertion of that key.
- [The Dart finalizer](../test/collection/events.dart) registers three
  tokens, detaches twice by identity around a fourth registration and a
  call, then updates the remaining token. Zero callback deliveries are
  allowed. The result is 7 + 5 + twice the input, starting at 6.
- [The callback body](../test/crossing/callback.dart) takes an input
  starting at 10. The constructor increments it. The sum through a
  positive integer minus the sum through its predecessor gives that
  integer. The body adds this difference to its argument. Registration
  and invocation from C are checked separately by the native caller.

The last two inputs advance by the iteration index modulo eight.
The runner sets REPEATS and one of PROPERTIES, EVENTS and CALLBACK.
Compile the caller and kernel as separate translation units with
`clang -O2 -g0 -fwrapv`. For the independent kernel check, compile the
chosen kernel twice with PROPERTIES and EVENTS respectively and link
both objects with `handles.verify.c`. The check enumerates all ordered
sequences of up to seven entries over three keys and a vacant slot.
It compares callback values with explicit sums. Repeat with REUSE set
for the properties kernel and the checker.

```c handles.h
#include <stdint.h>
#include <stddef.h>

typedef struct { int64_t id; } Key;
typedef struct Binding Binding;
struct Binding { const Key *key; Key *value; Binding *next; };
typedef struct Event Event;
struct Event { const Key *key; Event *next; const Key *target; Key *token; };
_Static_assert(sizeof(void *) == 8 && offsetof(Binding, next) == 16 &&
               offsetof(Event, next) == 8, "field offsets in the kernels");

Binding *lookup(Binding *, const Key *);
Event *detach(Event *, const Key *);
int64_t respond(int64_t n);
```

```c handles.caller.c
#include "handles.h"
#include <stdio.h>

#if defined(PROPERTIES)
static Key *readAt(Binding *map, Key *key) {
  Binding *slot = lookup(map, key);
  return slot ? slot->value : NULL;
}

static void put(Binding **map, Key *key, Key *value, Binding *space) {
  Binding *slot = lookup(*map, key);
  if (!slot) {
    if (!value) return;
    slot = space;
    slot->next = *map;
    *map = slot;
  }
  slot->key = value ? key : NULL;
  slot->value = value;
}

static int64_t readId(const Key *x) { return x ? x->id : -1; }

static int64_t exercise(int64_t i) {
  Key a = {i+3}, b = {a.id}, middle = {17}, value = {40};
  Key transient = {61}, replacement = {23};
  Binding *first = NULL, *last = NULL;
  Binding atA, atMiddle, temporary;
  put(&last, &middle, &value, &atMiddle);
  put(&first, &a, &middle, &atA);
  Key *watch = &value;
  if (readAt(first, &b)) return 1;
  if (readAt(last, &a)) return 2;
  put(&first, &b, &transient, &temporary);
  put(&first, &b, NULL, NULL);
  if (readAt(first, &b)) return 6;
  Key *held = &a, *live = readAt(first, held);
  if (!live) return 3;
  Key *found = readAt(last, live);
  if (!found) return 4;
  found->id = 41;
  int64_t observed = readId(watch);
  put(&first, &a, &replacement, NULL);
#ifdef REUSE
  put(&first, &b, found, NULL);
#else
  Binding atB;
  put(&first, &b, found, &atB);
#endif
  Key *alias = &b;
  int64_t other = readId(readAt(first, &a));
  put(&first, &a, NULL, NULL);
  if (readAt(first, held)) return 5;
  return observed*10000 + other*100 + readId(readAt(first, alias));
}
#elif defined(EVENTS)
static int64_t exercise(int64_t i) {
  Key item = {3}, key = {7}, live = {5};
  Key a = {11}, ticket = {20}, b = {12}, c = {13};
  Event first = {&key, NULL, &item, &a};
  Event second = {&item, &first, &item, &ticket};
  Event third = {&key, &second, &item, &b};
  Event *remaining = detach(&third, &key);
  Event fourth = {&key, remaining, &live, &c};
  int64_t result = respond(6 + (i & 7));
  detach(&fourth, &key);
  ticket.id += 1;
  return key.id + live.id + result;
}
#else
static int64_t exercise(int64_t i) {
  Key input = {11 + (i & 7)};
  return respond(input.id);
}
#endif

int main(void) {
  int64_t total = 0;
  for (int64_t i = 0; i < REPEATS; ++i) total += exercise(i);
  printf("%lld\n", (long long)total);
  return 0;
}
```

```c handles.kernel.c
#include "handles.h"

#ifdef PROPERTIES
Binding *lookup(Binding *node, const Key *key) {
  Binding *empty = NULL;
  for (; node; node = node->next) {
    if (node->key == key) return node;
#ifdef REUSE
    if (!node->key) empty = node;
#endif
  }
  return empty;
}
#else
#ifdef EVENTS
Event *detach(Event *head, const Key *key) {
  Event **p = &head;
  while (*p) {
    Event *entry = *p;
    if (entry->key == key) *p = entry->next;
    else p = &entry->next;
  }
  return head;
}
#endif

int64_t respond(int64_t n) {
  return n + (n > 0 ? n : 0);
}
#endif
```

```asm handles.arm64.S
#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2
#ifdef PROPERTIES
.globl NAME(lookup)
NAME(lookup):
  cbz x0, 2f
#ifdef REUSE
  mov x3, xzr
#endif
1:
  ldr x2, [x0]
  cmp x2, x1
  b.eq 2f
#ifdef REUSE
  cmp x2, #0
  csel x3, x0, x3, eq
#endif
  ldr x0, [x0, #16]
  cbnz x0, 1b
#ifdef REUSE
  mov x0, x3
#endif
2:
  ret
#else
#ifdef EVENTS
.globl NAME(detach)
NAME(detach):
  mov x2, x0
  mov x3, xzr
  cbz x2, 5f
1:
  ldp x4, x5, [x2]
  cmp x4, x1
  b.ne 3f
  cbz x3, 2f
  str x5, [x3, #8]
  b 4f
2:
  mov x0, x5
  b 4f
3:
  mov x3, x2
4:
  mov x2, x5
  cbnz x2, 1b
5:
  ret
#endif

.globl NAME(respond)
NAME(respond):
  cmp x0, #0
  csel x1, x0, xzr, gt
  add x0, x0, x1
  ret
#endif
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm handles.x64.S
.text
#ifdef PROPERTIES
.globl lookup
.type lookup,@function
lookup:
  movq %rdi, %rax
  testq %rax, %rax
  jz 2f
#ifdef REUSE
  xorl %edx, %edx
#endif
1:
#ifdef REUSE
  movq (%rax), %rcx
  cmpq %rsi, %rcx
  je 2f
  testq %rcx, %rcx
  cmovz %rax, %rdx
#else
  cmpq %rsi, (%rax)
  je 2f
#endif
  movq 16(%rax), %rax
  testq %rax, %rax
  jnz 1b
#ifdef REUSE
  movq %rdx, %rax
#endif
2:
  ret
.size lookup, .-lookup
#else
#ifdef EVENTS
.globl detach
.type detach,@function
detach:
  movq %rdi, %rax
  xorl %edx, %edx
  testq %rdi, %rdi
  jz 5f
1:
  movq 8(%rdi), %rcx
  cmpq %rsi, (%rdi)
  jne 3f
  testq %rdx, %rdx
  jz 2f
  movq %rcx, 8(%rdx)
  jmp 4f
2:
  movq %rcx, %rax
  jmp 4f
3:
  movq %rdi, %rdx
4:
  movq %rcx, %rdi
  testq %rdi, %rdi
  jnz 1b
5:
  ret
.size detach, .-detach
#endif

.globl respond
.type respond,@function
respond:
  xorl %eax, %eax
  testq %rdi, %rdi
  cmovg %rdi, %rax
  addq %rdi, %rax
  ret
.size respond, .-respond
#endif
.section .note.GNU-stack,"",@progbits
```

```c handles.verify.c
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
```
