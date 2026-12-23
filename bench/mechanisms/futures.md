# Functions that await

A loop awaits one call after the other. [Each await suspends its
function](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16855-L16930), also when the value is no future
(`value`). A future that a completer completes after the call (`pending`) is
awaited in the same way. A function that throws after its first await
(`error`) runs its `finally` and gives the error to the `catch` of the loop.

The calls get 0 to n - 1 and give one more or throw their number. The sums are
n(n + 1)/2, and n(n - 1)/2 with one more for each `finally`.

A suspended function in the C is a structure from `malloc` that ends with the
function. What goes on is put in [a queue](tasks.h), once for the awaited value
and once for the result.

## Native measurements

At [b70d05403](https://github.com/medz/dartc/commit/b70d05403) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 11 runs, and its C is that of Apple clang. Linux has the processor
time, the median of 7 runs, and its C is that of GCC 12 with `-O3`, since `-O2`
there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 5000000` | 376 M | 490 M | 0.77 | 106 ms | 67 ms | 1.58 |
| `pending 5000000` | 455 M | 970 M | 0.47 | 129 ms | 98 ms | 1.32 |
| `error 2000000` | 467 M | 324 M | 1.44 | 129 ms | 39 ms | 3.31 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 39,644 / 1,528 | 38,720 / 2,248 | 40,224 / 2,530 |
| File | 82,537 / 34,144 | 59,296 / 71,128 | 60,000 / 16,504 |

A round of `value` takes 362 instructions on macOS, with 14 calls and 57
branches that are taken. It makes three objects: the kept state of the call, its
future and what waits for that. The C has one block for all of it, and the
`malloc` of glibc gives that block back at once, while that of macOS takes most
of the time of the C there.

An error travels through a throw, a handler and a completion for each function.
The C passes a tag along the same queue.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `value 5000000` | 495 M | 357 M | 0.72 | 65.5 ms | 46.1 ms | 0.70 |
| `pending 5000000` | 900 M | 663 M | 0.74 | 96.8 ms | 78.8 ms | 0.81 |
| `error 2000000` | 320 M | 290 M | 0.91 | 38.6 ms | 31.9 ms | 0.83 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 1,528 / 1,116 | 2,248 / 1,412 | 2,530 / 1,238 |
| File | 34,136 / 33,832 | 71,128 / 71,008 | 16,504 / 16,216 |

The assembly keeps the queue in [registers](tasks.h) and jumps from the end of a
task to the next one, as in [streams](streams.md). Three quarters of the time is
the allocator, which both ask for the same.

## Program and expected output

```dart program.dart
// Arguments: value 5000000
// Arguments: pending 5000000
// Arguments: error 2000000

import 'dart:async';

var closed = 0;

Future<int> value(int i) async => await i + 1;

Future<int> pending(Future<int> before) async => await before + 1;

final class Failure(final int number);

Future<int> error(int i) async {
  try {
    if (await i >= 0) throw Failure(i);
    return 0;
  } finally {
    closed++;
  }
}

Future<void> main(List<String> args) async {
  final kind = args[0], n = int.parse(args[1]);
  var total = 0;
  for (var i = 0; i < n; i++) {
    if (kind == 'value') {
      total += await value(i);
    } else if (kind == 'pending') {
      final completer = Completer<int>();
      final result = pending(completer.future);
      completer.complete(i);
      total += await result;
    } else {
      try {
        total += await error(i);
      } on Failure catch (failure) {
        total += failure.number;
      }
    }
  }
  print(total + closed);
}
```

```text stdout.value
12500002500000
```

```text stdout.pending
12500002500000
```

```text stdout.error
2000001000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, char);
int main(int argc, char **argv) {
  printf("%lld\n", (long long)run(input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "tasks.h"
typedef struct Failure { int64_t number; } Failure;
typedef struct Future {
  bool done;
  int64_t value;
  Failure *error;
  Task *listener;
} Future;
static void await(Future *future, Task *task) {
  if (future->done) enqueue(task);
  else future->listener = task;
}
static void complete(Future *future, int64_t value, Failure *error) {
  *future = (Future){true, value, error, future->listener};
  if (future->listener) enqueue(future->listener);
}
/* A suspended call. It waits for `own` or for a future of the caller. */
typedef struct Call {
  Task task;
  Future own, result, *awaited;
} Call;
static Call *call(void (*run)(Task *), Future *awaited, int64_t value) {
  Call *call = allocate(sizeof(Call));
  *call = (Call){.task = {run}, .own = {true, value, NULL, NULL}};
  call->awaited = awaited ? awaited : &call->own;
  await(call->awaited, &call->task);
  return call;
}
static void increment(Task *task) {
  Call *call = (Call *)task;
  complete(&call->result, call->awaited->value + 1, NULL);
}
static int64_t closed;
static void fail(Task *task) {
  Call *call = (Call *)task;
  int64_t number = call->awaited->value;
  Failure *failure = NULL;
  if (number >= 0) {
    failure = allocate(sizeof(Failure));
    failure->number = number;
  }
  closed++;
  complete(&call->result, 0, failure);
}
typedef struct Loop {
  Task task;
  int64_t i, n, total;
  char kind;
  Call *call;
  Future *completer;
} Loop;
static void next(Task *task) {
  Loop *loop = (Loop *)task;
  if (loop->call) {
    Future result = loop->call->result;
    loop->total += result.error ? result.error->number : result.value;
    free(result.error);
    free(loop->call);
    free(loop->completer);
    loop->i++;
  }
  if (loop->i == loop->n) return;
  loop->completer = NULL;
  if (loop->kind == 'v') {
    loop->call = call(increment, NULL, loop->i);
  } else if (loop->kind == 'p') {
    loop->completer = allocate(sizeof(Future));
    *loop->completer = (Future){0};
    loop->call = call(increment, loop->completer, 0);
    complete(loop->completer, loop->i, NULL);
  } else {
    loop->call = call(fail, NULL, loop->i);
  }
  await(&loop->call->result, &loop->task);
}
int64_t run(int64_t n, char kind) {
  Loop loop = {.task = {next}, .n = n, .kind = kind};
  next(&loop.task);
  drain();
  return loop.total + closed;
}
```

## AArch64

```asm arm64.S
#include "tasks.h"
/* A future tells whether it is done, and has its value, its error and what
   waits for it. A call is a task with a future of its own, its result and the
   future that it awaits. x24 is the loop, a task with its rounds, its kind and
   the number of functions that ended. x25 is the round, x26 the sum, x27 the
   call and x28 its completer. */
#define VALUE 8
#define ERROR 16
#define LISTENER 24
#define OWN 8
#define RESULT 40
#define AWAITED 72
#define ROUNDS 8
#define KIND 16
#define CLOSED 24
/* Runs the task x1 when the future x0 is done. */
.macro AWAIT
  ldrb w9, [x0]
  cbnz w9, 8f
  str x1, [x0, #LISTENER]
  NEXT
8:
  ENQUEUE x1
  NEXT
.endm
/* Gives the future x0 the value x1 and the error x2. */
.macro COMPLETE
  mov w9, #1
  strb w9, [x0]
  stp x1, x2, [x0, #VALUE]
  ldr x0, [x0, #LISTENER]
  cbz x0, 8f
  ENQUEUE x0
8:
.endm
Lincrement:
  ldr x9, [x0, #AWAITED]
  ldr x1, [x9, #VALUE]
  add x1, x1, #1
  mov x2, #0
  add x0, x0, #RESULT
  COMPLETE
  NEXT
Lfail:
  ldr x9, [x0, #AWAITED]
  ldr x10, [x9, #VALUE]
  ldr x11, [x24, #CLOSED]
  add x11, x11, #1
  str x11, [x24, #CLOSED]
  mov x2, #0
  tbnz x10, #63, 1f
  stp x0, x10, [sp, #-16]!
  mov x0, #8
  bl NAME(malloc)
  cbz x0, Lexhausted
  mov x2, x0
  ldp x0, x10, [sp], #16
  str x10, [x2]
1:
  mov x1, #0
  add x0, x0, #RESULT
  COMPLETE
  NEXT
Lnext_round:
  ldp x9, x10, [x27, #RESULT + VALUE]
  cbz x10, 1f
  ldr x9, [x10]
1:
  add x26, x26, x9
  cbz x10, 1f
  mov x0, x10
  bl NAME(free)
1:
  mov x0, x27
  bl NAME(free)
  cbz x28, 1f
  mov x0, x28
  bl NAME(free)
1:
  add x25, x25, #1
Lround:
  ldr x9, [x24, #ROUNDS]
  cmp x25, x9
  b.eq Lover
  mov x28, #0
  ldrb w9, [x24, #KIND]
  cmp w9, #'p'
  b.ne 1f
  mov x0, #32
  bl NAME(malloc)
  cbz x0, Lexhausted
  mov x28, x0
  stp xzr, xzr, [x0]
  stp xzr, xzr, [x0, #ERROR]
1:
  mov x0, #80
  bl NAME(malloc)
  cbz x0, Lexhausted
  mov x27, x0
  adr x9, Lincrement
  adr x10, Lfail
  ldrb w11, [x24, #KIND]
  cmp w11, #'e'
  csel x9, x10, x9, eq
  mov w10, #1
  stp x9, x10, [x0]
  stp x25, xzr, [x0, #OWN + VALUE]
  stp xzr, xzr, [x0, #OWN + LISTENER]
  stp xzr, xzr, [x0, #RESULT + VALUE]
  add x9, x0, #OWN
  cmp x28, #0
  csel x9, x28, x9, ne
  stp xzr, x9, [x0, #RESULT + LISTENER]
  cbnz x28, 2f
  ENQUEUE x0
  b 3f
2:
  str x0, [x28, #LISTENER]
  mov x0, x28
  mov x1, x25
  mov x2, #0
  COMPLETE
3:
  add x0, x27, #RESULT
  mov x1, x24
  AWAIT
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-128]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x24, x25, [sp, #48]
  stp x26, x27, [sp, #64]
  str x28, [sp, #80]
  add x24, sp, #96
  mov x19, #0
  mov x20, #0
  mov x21, #0
  mov x22, #0
  mov x25, #0
  mov x26, #0
  adr x9, Lnext_round
  stp x9, x0, [x24]
  strb w1, [x24, #KIND]
  str xzr, [x24, #CLOSED]
  b Lround
/* The last round leaves the queue empty. */
Lover:
  NEXT
Ldrained:
  ldr x0, [x24, #CLOSED]
  add x0, x0, x26
  ldr x28, [sp, #80]
  ldp x26, x27, [sp, #64]
  ldp x24, x25, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #128
  ret
```

## System V AMD64

```asm x64.S
#include "tasks.h"
/* A future tells whether it is done, and has its value, its error and what
   waits for it. A call is a task with a future of its own, its result and the
   future that it awaits. The loop is a task on the stack with its rounds, its
   kind, the number of functions that ended, the sum and the completer. r14 is
   the round and r15 the call. */
#define VALUE 8
#define ERROR 16
#define LISTENER 24
#define OWN 8
#define RESULT 40
#define AWAITED 72
#define ROUNDS 8
#define KIND 16
#define CLOSED 24
#define TOTAL 32
#define COMPLETER 40
/* Gives the future rdi the value rsi and the error rdx. */
.macro COMPLETE
  movb $1, (%rdi)
  mov %rsi, VALUE(%rdi)
  mov %rdx, ERROR(%rdi)
  mov LISTENER(%rdi), %rdi
  test %rdi, %rdi
  je 8f
  ENQUEUE %rdi
8:
.endm
.Lincrement:
  mov AWAITED(%rdi), %rax
  mov VALUE(%rax), %rsi
  inc %rsi
  xor %edx, %edx
  add $RESULT, %rdi
  COMPLETE
  NEXT
.Lfail:
  mov AWAITED(%rdi), %rax
  mov VALUE(%rax), %rcx
  incq CLOSED(%rsp)
  xor %edx, %edx
  test %rcx, %rcx
  js 1f
  push %rdi
  push %rcx
  mov $8, %edi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  mov %rax, %rdx
  pop %rcx
  pop %rdi
  mov %rcx, (%rdx)
1:
  xor %esi, %esi
  add $RESULT, %rdi
  COMPLETE
  NEXT
.Lnext_round:
  mov RESULT + ERROR(%r15), %rdi
  test %rdi, %rdi
  je 1f
  mov (%rdi), %rax
  add %rax, TOTAL(%rsp)
  call free@PLT
  jmp 2f
1:
  mov RESULT + VALUE(%r15), %rax
  add %rax, TOTAL(%rsp)
2:
  mov %r15, %rdi
  call free@PLT
  mov COMPLETER(%rsp), %rdi
  test %rdi, %rdi
  je 3f
  call free@PLT
3:
  inc %r14
.Lround:
  cmp ROUNDS(%rsp), %r14
  je .Lover
  xor %eax, %eax
  cmpb $'p', KIND(%rsp)
  jne 1f
  mov $32, %edi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  pxor %xmm0, %xmm0
  movups %xmm0, (%rax)
  movups %xmm0, ERROR(%rax)
1:
  mov %rax, COMPLETER(%rsp)
  mov $80, %edi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  mov %rax, %r15
  lea .Lincrement(%rip), %rax
  lea .Lfail(%rip), %rcx
  cmpb $'e', KIND(%rsp)
  cmove %rcx, %rax
  mov %rax, (%r15)
  movq $1, OWN(%r15)
  mov %r14, OWN + VALUE(%r15)
  pxor %xmm0, %xmm0
  movups %xmm0, OWN + ERROR(%r15)
  movups %xmm0, RESULT(%r15)
  movups %xmm0, RESULT + ERROR(%r15)
  mov COMPLETER(%rsp), %rdi
  test %rdi, %rdi
  jne 2f
  lea OWN(%r15), %rax
  mov %rax, AWAITED(%r15)
  ENQUEUE %r15
  jmp 3f
2:
  mov %rdi, AWAITED(%r15)
  mov %r15, LISTENER(%rdi)
  mov %r14, %rsi
  xor %edx, %edx
  COMPLETE
3:
  mov %rsp, %rdi
  cmpb $0, RESULT(%r15)
  jne 4f
  mov %rdi, RESULT + LISTENER(%r15)
  NEXT
4:
  ENQUEUE %rdi
  NEXT
.globl run
run:
  push %rbp
  push %rbx
  push %r12
  push %r13
  push %r14
  push %r15
  sub $56, %rsp
  xor %ebx, %ebx
  xor %ebp, %ebp
  xor %r12d, %r12d
  xor %r13d, %r13d
  xor %r14d, %r14d
  lea .Lnext_round(%rip), %rax
  mov %rax, (%rsp)
  mov %rdi, ROUNDS(%rsp)
  mov %sil, KIND(%rsp)
  mov %rbx, CLOSED(%rsp)
  mov %rbx, TOTAL(%rsp)
  jmp .Lround
/* The last round leaves the queue empty. */
.Lover:
  NEXT
.Ldrained:
  mov CLOSED(%rsp), %rax
  add TOTAL(%rsp), %rax
  add $56, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  pop %rbp
  ret
```
