# Virtual dispatch

A list holds shapes of three classes in turn, and one call site asks each
for its area. The [method depends on the class of the
receiver](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14570-L14580).

The answer is the number of rounds times the sum of the areas. For i below
1,000 the area is i² if i is divisible by three, 2i if the remainder is one
and i² - 1 if it is two.

The class is the first word of a shape and names the code of `area`. The C
loads the shape, its class and the code, and makes an indirect call for each
shape. The assembly does the same.

## Program and expected output

```dart program.dart
// Arguments: 1000 20000

abstract interface class Shape {
  int area();
}

final class Square(final int side) implements Shape {
  @override
  int area() => side * side;
}

final class Rectangle(final int width, final int height) implements Shape {
  @override
  int area() => width * height;
}

final class Frame(final int outer, final int inner) implements Shape {
  @override
  int area() => outer * outer - inner * inner;
}

List<Shape> build(int n) => [
  for (var i = 0; i < n; i++)
    switch (i % 3) {
      0 => Square(i),
      1 => Rectangle(i, 2),
      _ => Frame(i, 1),
    },
];

int total(List<Shape> shapes, int rounds) {
  var total = 0;
  for (var round = 0; round < rounds; round++) {
    for (final shape in shapes) {
      total += shape.area();
    }
  }
  return total;
}

void main(List<String> args) {
  print(total(build(int.parse(args[0])), int.parse(args[1])));
}
```

```text stdout
4451077800000
```

## Common native caller

```c caller.c
#include "caller.h"
typedef struct Shape Shape;
typedef struct Class { int64_t (*area)(const Shape *); } Class;
struct Shape { const Class *class; int64_t a, b; };
extern int64_t square(const Shape *);
extern int64_t rectangle(const Shape *);
extern int64_t frame(const Shape *);
extern int64_t total(Shape **, int64_t, int64_t);
int main(int argc, char **argv) {
  static const Class classes[] = {{square}, {rectangle}, {frame}};
  int64_t n = input(argv[1]);
  Heap heap = reserve();
  Shape **shapes = take(&heap, n * sizeof(Shape *));
  for (int64_t i = 0; i < n; i++) {
    shapes[i] = take(&heap, sizeof(Shape));
    *shapes[i] = (Shape){&classes[i % 3], i, i % 3 == 1 ? 2 : 1};
  }
  printf("%lld\n", (long long)total(shapes, n, input(argv[2])));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
typedef struct Shape Shape;
typedef struct Class { int64_t (*area)(const Shape *); } Class;
struct Shape { const Class *class; int64_t a, b; };
int64_t square(const Shape *s) { return s->a * s->a; }
int64_t rectangle(const Shape *s) { return s->a * s->b; }
int64_t frame(const Shape *s) { return s->a * s->a - s->b * s->b; }
int64_t total(Shape **shapes, int64_t n, int64_t rounds) {
  int64_t total = 0;
  for (int64_t round = 0; round < rounds; round++)
    for (int64_t i = 0; i < n; i++)
      total += shapes[i]->class->area(shapes[i]);
  return total;
}
```

## AArch64

```asm arm64.S
#include "control.h"
.p2align 2
.globl NAME(square)
NAME(square):
  ldr x8, [x0, #8]
  mul x0, x8, x8
  ret
.globl NAME(rectangle)
NAME(rectangle):
  ldp x8, x9, [x0, #8]
  mul x0, x8, x9
  ret
.globl NAME(frame)
NAME(frame):
  ldp x8, x9, [x0, #8]
  mul x8, x8, x8
  msub x0, x9, x9, x8
  ret
.globl NAME(total)
NAME(total):
  stp x29, x30, [sp, #-64]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  str x23, [sp, #48]
  mov x19, x0
  add x20, x0, x1, lsl #3
  mov x21, x2
  mov x22, #0
  cmp x1, #0
  ccmp x2, #0, #4, gt
  b.le Ldone
Lround:
  mov x23, x19
Lshape:
  ldr x0, [x23], #8
  ldr x8, [x0]
  ldr x8, [x8]
  blr x8
  add x22, x22, x0
  cmp x23, x20
  b.ne Lshape
  subs x21, x21, #1
  b.ne Lround
Ldone:
  mov x0, x22
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldr x23, [sp, #48]
  ldp x29, x30, [sp], #64
  ret
```

## System V AMD64

```asm x64.S
#include "control.h"
.p2align 4
.globl NAME(square)
NAME(square):
  mov 8(%rdi), %rax
  imul %rax, %rax
  ret
.globl NAME(rectangle)
NAME(rectangle):
  mov 8(%rdi), %rax
  imul 16(%rdi), %rax
  ret
.globl NAME(frame)
NAME(frame):
  mov 8(%rdi), %rax
  mov 16(%rdi), %rcx
  imul %rax, %rax
  imul %rcx, %rcx
  sub %rcx, %rax
  ret
.p2align 4
.globl NAME(total)
NAME(total):
  push %rbx
  push %rbp
  push %r12
  push %r13
  push %r14
  mov %rdi, %r12
  lea (%rdi,%rsi,8), %r13
  mov %rdx, %r14
  xor %ebx, %ebx
  test %rsi, %rsi
  jle .Ldone
  test %rdx, %rdx
  jle .Ldone
.Lround:
  mov %r12, %rbp
.Lshape:
  mov (%rbp), %rdi
  mov (%rdi), %rax
  call *(%rax)
  add %rax, %rbx
  add $8, %rbp
  cmp %r13, %rbp
  jne .Lshape
  dec %r14
  jne .Lround
.Ldone:
  mov %rbx, %rax
  pop %r14
  pop %r13
  pop %r12
  pop %rbp
  pop %rbx
  ret
```
