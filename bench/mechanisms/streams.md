# Asynchronous generators

An `async*` function yields numbers and counts in its `finally` how often it
was left. [A yield waits while the subscription is paused and ends the
function once it is canceled](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19615-L19700).

One loop adds up the numbers below n of a single stream (`steady`). Another
takes the first number of each of n streams (`first`), which cancels them and
[waits for the `finally`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/stream.dart#L2146-L2173).
A listener [pauses](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/stream.dart#L2211-L2241) in
each event and goes on in a later microtask (`pause`). The sums are n(n - 1)/2
with one more for each stream that was left.

The C has the state of a stream and its subscription in one structure from
`malloc`. An event and the way back each go through [a queue](tasks.h).

## Native measurements

At [121507f23](https://github.com/medz/dartc/commit/121507f23) on an Apple M3 Max,
with Linux in a virtual machine there. macOS counts the cycles of the processor,
the median of 31 runs, and its C is that of Apple clang. Linux has the processor
time, the middle of three medians of 11 runs, and its C is that of GCC 12 with
`-O3`, since `-O2` there leaves loops alone that clang widens.

| Input | macOS: dartc | C | dartc / C | Linux ARM64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `steady 5000000` | 163 M | 96.2 M | 1.70 | 64 ms | 33 ms | 1.94 |
| `first 2000000` | 320 M | 190 M | 1.68 | 86 ms | 33 ms | 2.61 |
| `pause 2000000` | 143 M | 63.3 M | 2.26 | 39 ms | 20 ms | 1.95 |

The bytes are those of dartc and C. dartc brings its runtime and
libraries, for which the controls call the C library. Emulated x64 gives no
useful times, so none are here. The peak of memory on macOS is 2.2 / 1.6 MB.

| | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 57,160 / 2,304 | 56,192 / 2,488 | 58,192 / 2,719 |
| File | 115,363 / 34,128 | 104,496 / 71,240 | 105,584 / 16,568 |

A steady event allocates nothing. It takes about 192 instructions where the C
takes 128. No other task waits, so the generator goes on at once and an event
needs no turn of the queue, while the C puts two tasks there. What remains is
four frames: the subscription runs the generator, gives the value to the loop,
and that resumes the body, which saves eight registers and then waits for the
next event through a future.

The cycles of `steady` vary with where the linker puts the same instructions:
builds that differ in other functions took 163 M to 192 M.

A stream that is left (`first`) makes all its objects anew, and `listen` registers three
callbacks that only the loop has. In `pause` each event goes through the zone to
a closure, and what resumes the stream is an object in the queue.

### Assembly

| Input | macOS: C | Assembly | Assembly / C | Linux ARM64: C | Assembly | Assembly / C |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `steady 5000000` | 98.5 M | 51.2 M | 0.52 | 35.3 ms | 12.7 ms | 0.36 |
| `first 2000000` | 195 M | 157 M | 0.81 | 34.5 ms | 22.1 ms | 0.64 |
| `pause 2000000` | 64.7 M | 26.8 M | 0.41 | 21.4 ms | 6.27 ms | 0.29 |

| C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 2,304 / 1,132 | 2,488 / 1,428 | 2,719 / 1,198 |
| File | 34,136 / 33,832 | 71,240 / 71,040 | 16,568 / 16,216 |

The assembly keeps the queue in [registers](tasks.h) and jumps from the end of a
task to the next one. The C returns to a loop that loads the head, the tail and
the storage each time, and each load waits for the store of the last task. A
third of `first` is not the allocator.

## Program and expected output

```dart program.dart
// Arguments: steady 5000000
// Arguments: first 2000000
// Arguments: pause 2000000

import 'dart:async';

var closed = 0;

Stream<int> numbers(int start) async* {
  try {
    for (var i = start; ; i++) {
      yield i;
    }
  } finally {
    closed++;
  }
}

Future<int> steady(int n) async {
  var total = 0;
  await for (final value in numbers(0)) {
    if (value == n) break;
    total += value;
  }
  return total;
}

Future<int> first(int n) async {
  var total = 0;
  for (var i = 0; i < n; i++) {
    await for (final value in numbers(i)) {
      total += value;
      break;
    }
  }
  return total;
}

Future<int> pause(int n) {
  final result = Completer<int>();
  var total = 0;
  late final StreamSubscription<int> subscription;
  void resume() => subscription.resume();
  subscription = numbers(0).listen((value) {
    if (value == n) {
      result.complete(subscription.cancel().then((_) => total));
      return;
    }
    total += value;
    subscription.pause();
    scheduleMicrotask(resume);
  });
  return result.future;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  final total = await switch (args[0]) {
    'steady' => steady(n),
    'first' => first(n),
    _ => pause(n),
  };
  print(total + closed);
}
```

```text stdout.steady
12499997500001
```

```text stdout.first
2000001000000
```

```text stdout.pause
1999999000001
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
static int64_t closed;
/* A generator and its subscription. `body` goes on after a yield, `event`
   gives the number to the listener. */
typedef struct Stream {
  Task body, event;
  void (*listener)(struct Stream *, int64_t);
  Task *canceled; /* What waits for the end. */
  int64_t next;
  bool isPaused, isCanceled, isWaiting;
  void *owner;
} Stream;
#define FROM(type, member, task) \
  ((type *)((char *)(task) - offsetof(type, member)))
static void yield(Task *task) {
  Stream *stream = FROM(Stream, body, task);
  if (!stream->isCanceled) {
    enqueue(&stream->event);
    return;
  }
  closed++;
  enqueue(stream->canceled);
}
static void deliver(Task *task) {
  Stream *stream = FROM(Stream, event, task);
  stream->listener(stream, stream->next++);
  if (stream->isPaused) stream->isWaiting = true;
  else enqueue(&stream->body);
}
static void resume(Stream *stream) {
  stream->isPaused = false;
  if (!stream->isWaiting) return;
  stream->isWaiting = false;
  enqueue(&stream->body);
}
static Stream *listen(int64_t start, void (*listener)(Stream *, int64_t),
                      void *owner) {
  Stream *stream = allocate(sizeof(Stream));
  *stream = (Stream){{yield}, {deliver}, listener, NULL, start,
                     false, false, false, owner};
  enqueue(&stream->body);
  return stream;
}
static void cancel(Stream *stream, Task *then) {
  stream->isCanceled = true;
  stream->canceled = then;
}
typedef struct Loop {
  Task ended, resumed;
  int64_t i, n, total;
  char kind;
  Stream *stream;
} Loop;
static void on_number(Stream *stream, int64_t value) {
  Loop *loop = stream->owner;
  if (loop->kind == 'f') {
    loop->total += value;
    cancel(stream, &loop->ended);
  } else if (value == loop->n) {
    cancel(stream, &loop->ended);
  } else {
    loop->total += value;
    if (loop->kind != 'p') return;
    stream->isPaused = true;
    enqueue(&loop->resumed);
  }
}
static void on_resume(Task *task) { resume(FROM(Loop, resumed, task)->stream); }
static void on_end(Task *task) {
  Loop *loop = FROM(Loop, ended, task);
  free(loop->stream);
  if (loop->kind == 'f' && ++loop->i < loop->n)
    loop->stream = listen(loop->i, on_number, loop);
}
int64_t run(int64_t n, char kind) {
  Loop loop = {{on_end}, {on_resume}, 0, n, 0, kind, NULL};
  loop.stream = listen(0, on_number, &loop);
  drain();
  return loop.total + closed;
}
```

## AArch64

```asm arm64.S
#include "tasks.h"
/* A stream has its body, its event, the listener, what waits for its end, the
   next number, its flags and its owner. x24 is the loop, with what runs at the
   end, what goes on after a pause, the round, the rounds, the sum, the kind and
   the stream. x25 counts the streams that were left. */
#define EVENT 8
#define LISTENER 16
#define CANCELED 24
#define NUMBER 32
#define PAUSED 40
#define LEFT 41
#define WAITING 42
#define OWNER 48
#define RESUMED 8
#define ROUND 16
#define ROUNDS 24
#define TOTAL 32
#define KIND 40
#define STREAM 48
Lyield:
  ldrb w9, [x0, #LEFT]
  cbnz w9, 1f
  add x0, x0, #EVENT
  ENQUEUE x0
  NEXT
1:
  add x25, x25, #1
  ldr x0, [x0, #CANCELED]
  ENQUEUE x0
  NEXT
Ldeliver:
  sub x26, x0, #EVENT
  ldr x1, [x26, #NUMBER]
  ldr x9, [x26, #LISTENER]
  add x10, x1, #1
  str x10, [x26, #NUMBER]
  mov x0, x26
  blr x9
  ldrb w9, [x26, #PAUSED]
  cbnz w9, 1f
  ENQUEUE x26
  NEXT
1:
  strb w9, [x26, #WAITING]
  NEXT
Lon_number:
  ldr x11, [x0, #OWNER]
  ldp x12, x13, [x11, #ROUNDS]
  ldrb w14, [x11, #KIND]
  cmp w14, #'f'
  b.eq 1f
  cmp x1, x12
  b.eq 2f
  add x13, x13, x1
  str x13, [x11, #TOTAL]
  cmp w14, #'p'
  b.eq 3f
  ret
1:
  add x13, x13, x1
  str x13, [x11, #TOTAL]
2:
  mov w9, #1
  strb w9, [x0, #LEFT]
  str x11, [x0, #CANCELED]
  ret
3:
  mov w9, #1
  strb w9, [x0, #PAUSED]
  add x0, x11, #RESUMED
  mov x27, x30
  ENQUEUE x0
  ret x27
Lon_resume:
  ldr x0, [x0, #STREAM - RESUMED]
  strb wzr, [x0, #PAUSED]
  ldrb w9, [x0, #WAITING]
  cbz w9, 1f
  strb wzr, [x0, #WAITING]
  ENQUEUE x0
1:
  NEXT
Lon_end:
  ldr x0, [x24, #STREAM]
  bl NAME(free)
  ldrb w9, [x24, #KIND]
  cmp w9, #'f'
  b.ne 1f
  ldp x9, x10, [x24, #ROUND]
  add x9, x9, #1
  str x9, [x24, #ROUND]
  cmp x9, x10
  b.ge 1f
  bl Llisten
1:
  NEXT
/* Makes the stream that starts at the number of the round. */
Llisten:
  mov x27, x30
  mov x0, #56
  bl NAME(malloc)
  cbz x0, Lexhausted
  adr x9, Lyield
  adr x10, Ldeliver
  stp x9, x10, [x0]
  adr x9, Lon_number
  stp x9, xzr, [x0, #LISTENER]
  ldr x9, [x24, #ROUND]
  stp x9, xzr, [x0, #NUMBER]
  str x24, [x0, #OWNER]
  str x0, [x24, #STREAM]
  ENQUEUE x0
  ret x27
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-144]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  str x27, [sp, #80]
  add x24, sp, #88
  mov x19, #0
  mov x20, #0
  mov x21, #0
  mov x22, #0
  mov x25, #0
  adr x9, Lon_end
  adr x10, Lon_resume
  stp x9, x10, [x24]
  stp xzr, x0, [x24, #ROUND]
  str xzr, [x24, #TOTAL]
  strb w1, [x24, #KIND]
  bl Llisten
  NEXT
Ldrained:
  ldr x0, [x24, #TOTAL]
  add x0, x0, x25
  ldr x27, [sp, #80]
  ldp x25, x26, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #144
  ret
```

## System V AMD64

```asm x64.S
#include "tasks.h"
/* A stream has its body, its event, the listener, what waits for its end, the
   next number, its flags and its owner. r14 is the loop, with what runs at the
   end, what goes on after a pause, the round, the rounds, the sum, the kind,
   the stream and how many streams were left. */
#define EVENT 8
#define LISTENER 16
#define CANCELED 24
#define NUMBER 32
#define PAUSED 40
#define LEFT 41
#define WAITING 42
#define OWNER 48
#define RESUMED 8
#define ROUND 16
#define ROUNDS 24
#define TOTAL 32
#define KIND 40
#define STREAM 48
#define COUNT 56
.Lyield:
  cmpb $0, LEFT(%rdi)
  jne 1f
  add $EVENT, %rdi
  ENQUEUE %rdi
  NEXT
1:
  incq COUNT(%r14)
  mov CANCELED(%rdi), %rdi
  ENQUEUE %rdi
  NEXT
.Ldeliver:
  lea -EVENT(%rdi), %r15
  mov NUMBER(%r15), %rsi
  lea 1(%rsi), %rax
  mov %rax, NUMBER(%r15)
  mov %r15, %rdi
  call *LISTENER(%r15)
  cmpb $0, PAUSED(%r15)
  jne 1f
  ENQUEUE %r15
  NEXT
1:
  movb $1, WAITING(%r15)
  NEXT
.Lon_number:
  mov OWNER(%rdi), %rdx
  movzbl KIND(%rdx), %ecx
  cmp $'f', %cl
  je 1f
  cmp ROUNDS(%rdx), %rsi
  je 2f
  add %rsi, TOTAL(%rdx)
  cmp $'p', %cl
  je 3f
  ret
1:
  add %rsi, TOTAL(%rdx)
2:
  movb $1, LEFT(%rdi)
  mov %rdx, CANCELED(%rdi)
  ret
3:
  movb $1, PAUSED(%rdi)
  lea RESUMED(%rdx), %rdi
  push %rax
  ENQUEUE %rdi
  pop %rax
  ret
.Lon_resume:
  mov STREAM - RESUMED(%rdi), %rdi
  movb $0, PAUSED(%rdi)
  cmpb $0, WAITING(%rdi)
  je 1f
  movb $0, WAITING(%rdi)
  ENQUEUE %rdi
1:
  NEXT
.Lon_end:
  mov STREAM(%r14), %rdi
  call free@PLT
  cmpb $'f', KIND(%r14)
  jne 1f
  mov ROUND(%r14), %rax
  inc %rax
  mov %rax, ROUND(%r14)
  cmp ROUNDS(%r14), %rax
  jl .Llisten
1:
  NEXT
/* Makes the stream that starts at the number of the round. */
.Llisten:
  mov $56, %edi
  call malloc@PLT
  test %rax, %rax
  je .Lexhausted
  lea .Lyield(%rip), %rcx
  mov %rcx, (%rax)
  lea .Ldeliver(%rip), %rcx
  mov %rcx, EVENT(%rax)
  lea .Lon_number(%rip), %rcx
  mov %rcx, LISTENER(%rax)
  mov ROUND(%r14), %rcx
  mov %rcx, NUMBER(%rax)
  movl $0, PAUSED(%rax)
  mov %r14, OWNER(%rax)
  mov %rax, STREAM(%r14)
  mov %rax, %rdi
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
  sub $72, %rsp
  mov %rsp, %r14
  xor %ebx, %ebx
  xor %ebp, %ebp
  xor %r12d, %r12d
  xor %r13d, %r13d
  lea .Lon_end(%rip), %rax
  mov %rax, (%r14)
  lea .Lon_resume(%rip), %rax
  mov %rax, RESUMED(%r14)
  mov %rbx, ROUND(%r14)
  mov %rdi, ROUNDS(%r14)
  mov %rbx, TOTAL(%r14)
  mov %rbx, COUNT(%r14)
  mov %sil, KIND(%r14)
  jmp .Llisten
.Ldrained:
  mov TOTAL(%r14), %rax
  add COUNT(%r14), %rax
  add $72, %rsp
  pop %r15
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  pop %rbp
  ret
```
