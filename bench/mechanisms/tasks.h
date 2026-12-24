/* The queue of what runs next, for the notes on asynchronous code. A task is
   part of what it goes on with. */
#include "control.h"
#ifdef __ASSEMBLER__

/* The queue stays in registers from one task to the next: where it is, its
   head, its tail and its capacity. A task gets itself as its argument and ends
   with NEXT, which jumps to the one after it. */
#ifdef __aarch64__

.macro ENQUEUE task
  sub x9, x21, x20
  cmp x9, x22
  b.ne 9f
  mov x1, \task
  bl Lwiden_queue
  mov \task, x1
9:
  sub x10, x22, #1
  and x9, x21, x10
  str \task, [x19, x9, lsl #3]
  add x21, x21, #1
.endm

.macro NEXT
  cmp x20, x21
  b.eq Ldrained
  sub x10, x22, #1
  and x9, x20, x10
  ldr x0, [x19, x9, lsl #3]
  add x20, x20, #1
  ldr x9, [x0]
  br x9
.endm

.p2align 2
/* Doubles the capacity, and keeps x1. */
Lwiden_queue:
  stp x1, x30, [sp, #-32]!
  lsl x0, x22, #4
  mov x9, #128
  cmp x22, #0
  csel x0, x9, x0, eq
  str x0, [sp, #16]
  bl NAME(malloc)
  cbz x0, Lexhausted
  ldr x9, [sp, #16]
  str x0, [sp, #16]
  sub x10, x22, #1
  lsr x22, x9, #3
  sub x11, x22, #1
  mov x12, x20
1:
  cmp x12, x21
  b.eq 2f
  and x13, x12, x10
  ldr x14, [x19, x13, lsl #3]
  and x13, x12, x11
  str x14, [x0, x13, lsl #3]
  add x12, x12, #1
  b 1b
2:
  mov x0, x19
  bl NAME(free)
  ldr x19, [sp, #16]
  ldp x1, x30, [sp], #32
  ret
Lexhausted:
  bl NAME(exhausted)

#else

.macro ENQUEUE task
  mov %r12, %rax
  sub %rbp, %rax
  cmp %r13, %rax
  jne 9f
  mov \task, %rsi
  call .Lwiden_queue
  mov %rsi, \task
9:
  lea -1(%r13), %rax
  and %r12, %rax
  mov \task, (%rbx,%rax,8)
  inc %r12
.endm

.macro NEXT
  cmp %r12, %rbp
  je .Ldrained
  lea -1(%r13), %rax
  and %rbp, %rax
  mov (%rbx,%rax,8), %rdi
  inc %rbp
  jmp *(%rdi)
.endm

.p2align 4
/* Doubles the capacity, and keeps rsi. The stack is aligned for a call at
   each task. */
.Lwiden_queue:
  push %rsi
  mov %r13, %rdi
  shl $4, %rdi
  mov $128, %eax
  cmove %rax, %rdi
  push %rdi
  push %rdi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  lea -1(%r13), %rdx
  pop %r13
  shr $3, %r13
  lea -1(%r13), %rcx
  mov %rbp, %rsi
1:
  cmp %r12, %rsi
  je 2f
  mov %rsi, %rdi
  and %rdx, %rdi
  mov (%rbx,%rdi,8), %r8
  mov %rsi, %rdi
  and %rcx, %rdi
  mov %r8, (%rax,%rdi,8)
  inc %rsi
  jmp 1b
2:
  mov %rbx, %rdi
  mov %rax, %rbx
  push %rax
  call free@PLT
  pop %rax
  pop %rax
  pop %rsi
  ret
.Lexhausted:
  call exhausted

#endif
#else

#include <stdlib.h>
#define INLINE __attribute__((always_inline)) static inline

typedef struct Task { void (*run)(struct Task *); } Task;

/* A ring, whose capacity is a power of two and doubles when it is full. */
static Task **queue;
static uint64_t queue_head, queue_tail, queue_capacity;

static inline void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}

static inline void enqueue(Task *task) {
  if (queue_tail - queue_head == queue_capacity) {
    uint64_t capacity = queue_capacity ? 2 * queue_capacity : 16;
    Task **wider = allocate(capacity * sizeof(Task *));
    for (uint64_t i = queue_head; i != queue_tail; i++)
      wider[i & (capacity - 1)] = queue[i & (queue_capacity - 1)];
    free(queue);
    queue = wider;
    queue_capacity = capacity;
  }
  queue[queue_tail++ & (queue_capacity - 1)] = task;
}

/* Runs what is in the queue until nothing is. */
static inline void drain(void) {
  while (queue_head != queue_tail) {
    Task *task = queue[queue_head++ & (queue_capacity - 1)];
    task->run(task);
  }
}

#endif
