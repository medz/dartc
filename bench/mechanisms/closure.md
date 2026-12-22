# A capturing closure called in a loop

A closure captures a number that never changes and a counter that it
increments. The input selects one of two closures, so the loop has to call
through the function object. [Its body runs in the captured
scope](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13694-L13700).

An odd factor f selects x → fx + 1 modulo 2³². It starts at zero and gives
(fᵏ - 1)/(f - 1) after k steps. The values alternate between even and odd,
so half of the steps count.

The closure is a structure with its code, the factor and the address of the
counter. It never escapes, so it is on the stack. The C loads the code and
calls it for each step. The assembly keeps the code in a register.

## Program and expected output

```dart program.dart
// Arguments: 30000000 1664525

int repeat(int times, int value, int Function(int) step) {
  for (var i = 0; i < times; i++) {
    value = step(value);
  }
  return value;
}

void main(List<String> args) {
  final times = int.parse(args[0]);
  final factor = int.parse(args[1]);
  var odd = 0;

  int scale(int x) {
    if (x.isOdd) odd++;
    return (x * factor + 1) & 0xffffffff;
  }

  int shift(int x) {
    if (x.isOdd) odd++;
    return (x + factor) & 0xffffffff;
  }

  print(repeat(times, 0, factor.isOdd ? scale : shift));
  print(odd);
}
```

```text stdout
3990056576
15000000
```

## Common native caller

```c caller.c
#include "caller.h"
extern int64_t run(int64_t, int64_t, int64_t *);
int main(int argc, char **argv) {
  int64_t odd = 0;
  int64_t value = run(input(argv[1]), input(argv[2]), &odd);
  printf("%lld\n%lld\n", (long long)value, (long long)odd);
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Step Step;
struct Step {
  int64_t (*code)(Step *, int64_t);
  int64_t factor, *odd;
};
static int64_t scale(Step *step, int64_t x) {
  if (x & 1) ++*step->odd;
  return (x * step->factor + 1) & 0xffffffff;
}
static int64_t shift(Step *step, int64_t x) {
  if (x & 1) ++*step->odd;
  return (x + step->factor) & 0xffffffff;
}
static int64_t repeat(int64_t times, int64_t value, Step *step) {
  for (int64_t i = 0; i < times; i++) value = step->code(step, value);
  return value;
}
int64_t run(int64_t times, int64_t factor, int64_t *odd) {
  Step step = {factor & 1 ? scale : shift, factor, odd};
  return repeat(times, 0, &step);
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
/* x0 names the captured factor and counter, x1 is the argument. */
Lscale:
  ldp x8, x9, [x0]
  tbz x1, #0, 1f
  ldr x10, [x9]
  add x10, x10, #1
  str x10, [x9]
1:
  mov w9, #1
  madd w0, w1, w8, w9
  ret
Lshift:
  ldp x8, x9, [x0]
  tbz x1, #0, 1f
  ldr x10, [x9]
  add x10, x10, #1
  str x10, [x9]
1:
  add w0, w1, w8
  ret
.globl NAME(run)
NAME(run):
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x1, x2, [sp, #32]
  mov x19, x0
  adr x8, Lscale
  adr x9, Lshift
  tst x1, #1
  csel x20, x8, x9, ne
  mov x1, #0
  cmp x19, #0
  b.le Ldone
Lstep:
  add x0, sp, #32
  blr x20
  mov x1, x0
  subs x19, x19, #1
  b.ne Lstep
Ldone:
  mov x0, x1
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #48
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
/* rdi names the captured factor and counter, rsi is the argument. */
.Lscale:
  test $1, %sil
  je 1f
  mov 8(%rdi), %rax
  incq (%rax)
1:
  mov (%rdi), %eax
  imul %esi, %eax
  inc %eax
  ret
.p2align 4
.Lshift:
  test $1, %sil
  je 1f
  mov 8(%rdi), %rax
  incq (%rax)
1:
  mov (%rdi), %eax
  add %esi, %eax
  ret
.p2align 4
.globl NAME(run)
NAME(run):
  push %rbx
  push %rbp
  sub $24, %rsp
  mov %rsi, (%rsp)
  mov %rdx, 8(%rsp)
  mov %rdi, %rbx
  lea .Lscale(%rip), %rbp
  lea .Lshift(%rip), %rax
  test $1, %sil
  cmove %rax, %rbp
  xor %eax, %eax
  test %rbx, %rbx
  jle .Ldone
.Lstep:
  mov %rsp, %rdi
  mov %rax, %rsi
  call *%rbp
  dec %rbx
  jne .Lstep
.Ldone:
  add $24, %rsp
  pop %rbp
  pop %rbx
  ret
```
