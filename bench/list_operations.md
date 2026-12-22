# List operations

This is a complete program for the operations of
[#252](https://github.com/medz/dartc/issues/252). It updates every element
of a list, appends to long and to short lists, and makes stores that fail.
An argument from 1 to 4 selects one of these parts, so each can be timed
by itself. Without one the program runs all four.

A list in the controls has the same fields as in dartc: a kind, a capacity,
its storage and a length. Every access checks the index and every change
checks the kind. Growth doubles the capacity, copies the elements and leaves
the rest zero.

**Allocation differs.** The controls call `calloc` and `free`. dartc
allocates from its heap and collects. A failed store in dartc raises an
error that the caller catches. In the controls it returns zero.

Run `dart run bench/compare.dart --references HEAD^ bench/list_operations.md`
with the current `build/dartc`. See
[native references](README.md#native-references) for the protocol and
[#252](https://github.com/medz/dartc/issues/252) for results.

## Program and expected output

```dart program.dart
int index(List<int> list, int rounds) {
  var sum = 0;
  for (var r = 0; r < rounds; r++) {
    for (var i = 0; i < list.length; i++) {
      list[i] += r;
      sum += list[i];
    }
  }
  return sum;
}

int append(int n, int rounds) {
  var sum = 0;
  for (var r = 0; r < rounds; r++) {
    final list = <int>[];
    for (var i = 0; i < n; i++) {
      list.add(i + r);
    }
    sum += list[n - 1] + list.length;
  }
  return sum;
}

bool store(List<int> list, int i, int value) {
  try {
    list[i] = value;
    return true;
  } on RangeError {
    return false;
  } on UnsupportedError {
    return false;
  }
}

int failures(List<int> list, List<int> frozen, int rounds) {
  var failed = 0;
  for (var r = 0; r < rounds; r++) {
    if (!store(list, list.length, r)) failed++;
    if (!store(frozen, r & 7, r)) failed++;
  }
  return failed;
}

void main(List<String> args) {
  final part = args.length == 0 ? 0 : int.parse(args[0]);
  final list = List<int>.filled(1000, 1);
  final frozen = List<int>.unmodifiable(list);
  if (part == 0 || part == 1) print(index(list, 400000));
  if (part == 0 || part == 2) print(append(1000, 200000));
  if (part == 0 || part == 3) print(append(10, 4000000));
  if (part == 0 || part == 4) print(failures(list, frozen, 40000000));
}
```

```text stdout
-7780077406709551616
20399700000
8000074000000
80000000
```

## Common native caller

```c caller.c
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { Fixed = 1, Growable, Frozen };
typedef struct { int64_t kind, capacity, *data, length; } List;
extern int64_t index_list(List *, int64_t);
extern int64_t append(int64_t, int64_t);
extern int64_t failures(List *, List *, int64_t);
List *make_list(int64_t kind, int64_t length) {
  List *list = calloc(1, sizeof *list);
  if (!list) abort();
  list->kind = kind; list->capacity = list->length = length;
  if (length && !(list->data = calloc(length, 8))) abort();
  return list;
}
void grow_list(List *list) {
  int64_t wanted = 2 * list->capacity + 1;
  int64_t *data = calloc(wanted, 8);
  if (!data) abort();
  if (list->capacity) memcpy(data, list->data, list->capacity * 8);
  free(list->data);
  list->data = data; list->capacity = wanted;
}
void free_list(List *list) { free(list->data); free(list); }
int main(int argc, char **argv) {
  int part = argc == 1 ? 0 : atoi(argv[1]);
  List *list = make_list(Fixed, 1000), *frozen = make_list(Frozen, 1000);
  for (int i = 0; i < 1000; i++) list->data[i] = frozen->data[i] = 1;
  if (!part || part == 1) printf("%lld\n", (long long)index_list(list, 400000));
  if (!part || part == 2) printf("%lld\n", (long long)append(1000, 200000));
  if (!part || part == 3) printf("%lld\n", (long long)append(10, 4000000));
  if (!part || part == 4) printf("%lld\n", (long long)failures(list, frozen, 40000000));
  return 0;
}
```

## C

```c kernel.c
#include <stdint.h>
#include <stdlib.h>
enum { Fixed = 1, Growable, Frozen };
typedef struct { int64_t kind, capacity, *data, length; } List;
extern List *make_list(int64_t, int64_t);
extern void grow_list(List *), free_list(List *);
int64_t index_list(List *list, int64_t rounds) {
  int64_t sum = 0;
  for (int64_t r = 0; r < rounds; r++)
    for (int64_t i = 0; i < list->length; i++) {
      if ((uint64_t)i >= (uint64_t)list->length || list->kind == Frozen) abort();
      list->data[i] += r;
      sum += list->data[i];
    }
  return sum;
}
int64_t append(int64_t n, int64_t rounds) {
  int64_t sum = 0;
  for (int64_t r = 0; r < rounds; r++) {
    List *list = make_list(Growable, 0);
    for (int64_t i = 0; i < n; i++) {
      if (list->kind != Growable) abort();
      if (list->length == list->capacity) grow_list(list);
      list->data[list->length++] = i + r;
    }
    if ((uint64_t)(n - 1) >= (uint64_t)list->length) abort();
    sum += list->data[n - 1] + list->length;
    free_list(list);
  }
  return sum;
}
__attribute__((noinline)) static int store(List *list, int64_t i, int64_t value) {
  if (list->kind == Frozen) return 0;
  if ((uint64_t)i >= (uint64_t)list->length) return 0;
  list->data[i] = value;
  return 1;
}
int64_t failures(List *list, List *frozen, int64_t rounds) {
  int64_t failed = 0;
  for (int64_t r = 0; r < rounds; r++) {
    if (!store(list, list->length, r)) failed++;
    if (!store(frozen, r & 7, r)) failed++;
  }
  return failed;
}
```

## AArch64

```asm arm64.S
.text
.p2align 2
#ifdef __APPLE__
#define N(x) _##x
#else
#define N(x) x
#endif
.globl N(index_list)
N(index_list):
    mov x9, x0
    mov x0, #0
    mov x2, #0
    ldr x5, [x9]
    ldp x3, x4, [x9, #16]
    cmp x4, #0
    b.le 3f
1:  cmp x2, x1
    b.ge 3f
    mov x6, x3
    mov x7, x4
2:  cmp x5, #3
    b.eq 4f
    ldr x8, [x6]
    add x8, x8, x2
    str x8, [x6], #8
    add x0, x0, x8
    subs x7, x7, #1
    b.ne 2b
    add x2, x2, #1
    b 1b
3:  ret
4:  b N(abort)
.globl N(append)
N(append):
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    mov x19, x0
    mov x20, x1
    mov x21, #0
    mov x22, #0
1:  cmp x21, x20
    b.ge 5f
    mov x0, #2
    mov x1, #0
    bl N(make_list)
    mov x23, x0
    mov x24, #0
    mov x25, #0
    mov x26, #0
2:  cmp x24, x19
    b.ge 4f
    cmp x24, x25
    b.ne 3f
    mov x0, x23
    bl N(grow_list)
    ldp x25, x26, [x23, #8]
3:  add x9, x24, x21
    str x9, [x26, x24, lsl #3]
    add x24, x24, #1
    str x24, [x23, #24]
    b 2b
4:  sub x9, x19, #1
    cmp x9, x24
    b.hs 6f
    ldr x9, [x26, x9, lsl #3]
    add x22, x22, x9
    add x22, x22, x24
    mov x0, x23
    bl N(free_list)
    add x21, x21, #1
    b 1b
5:  mov x0, x22
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x29, x30, [sp], #80
    ret
6:  bl N(abort)
store:
    ldr x3, [x0]
    cmp x3, #3
    b.eq 1f
    ldp x4, x3, [x0, #16]
    cmp x1, x3
    b.hs 1f
    str x2, [x4, x1, lsl #3]
    mov x0, #1
    ret
1:  mov x0, #0
    ret
.globl N(failures)
N(failures):
    mov x13, x30
    mov x9, x0
    mov x10, x1
    mov x11, #0
    mov x12, #0
    mov x14, x2
1:  cmp x11, x14
    b.ge 2f
    mov x0, x9
    ldr x1, [x9, #24]
    mov x2, x11
    bl store
    eor x0, x0, #1
    add x12, x12, x0
    mov x0, x10
    and x1, x11, #7
    mov x2, x11
    bl store
    eor x0, x0, #1
    add x12, x12, x0
    add x11, x11, #1
    b 1b
2:  mov x0, x12
    ret x13
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

## System V AMD64

```asm x64.S
.text
.p2align 4
.globl index_list
index_list:
    xor %eax, %eax
    xor %ecx, %ecx
    mov (%rdi), %r8
    mov 16(%rdi), %r9
    mov 24(%rdi), %r10
    test %r10, %r10
    jle 3f
1:  cmp %rsi, %rcx
    jge 3f
    xor %edx, %edx
2:  cmp $3, %r8
    je 4f
    mov (%r9,%rdx,8), %r11
    add %rcx, %r11
    mov %r11, (%r9,%rdx,8)
    add %r11, %rax
    inc %rdx
    cmp %r10, %rdx
    jl 2b
    inc %rcx
    jmp 1b
3:  ret
4:  push %rax
    call abort@PLT
.globl append
append:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    sub $24, %rsp
    mov %rdi, %r12
    mov %rsi, (%rsp)
    movq $0, 8(%rsp)
    xor %r13d, %r13d
1:  cmp (%rsp), %r13
    jge 5f
    mov $2, %edi
    xor %esi, %esi
    call make_list@PLT
    mov %rax, %rbx
    xor %ebp, %ebp
    xor %r14d, %r14d
    xor %r15d, %r15d
2:  cmp %r12, %rbp
    jge 4f
    cmp %r14, %rbp
    jne 3f
    mov %rbx, %rdi
    call grow_list@PLT
    mov 8(%rbx), %r14
    mov 16(%rbx), %r15
3:  lea (%rbp,%r13), %rax
    mov %rax, (%r15,%rbp,8)
    inc %rbp
    mov %rbp, 24(%rbx)
    jmp 2b
4:  lea -1(%r12), %rax
    cmp %rbp, %rax
    jae 6f
    mov (%r15,%rax,8), %rax
    add %rbp, %rax
    add %rax, 8(%rsp)
    mov %rbx, %rdi
    call free_list@PLT
    inc %r13
    jmp 1b
5:  mov 8(%rsp), %rax
    add $24, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
6:  call abort@PLT
store:
    cmpq $3, (%rdi)
    je 1f
    cmp 24(%rdi), %rsi
    jae 1f
    mov 16(%rdi), %rax
    mov %rdx, (%rax,%rsi,8)
    mov $1, %eax
    ret
1:  xor %eax, %eax
    ret
.globl failures
failures:
    mov %rdi, %r8
    mov %rsi, %r9
    mov %rdx, %r10
    xor %ecx, %ecx
    xor %r11d, %r11d
1:  cmp %r10, %rcx
    jge 2f
    mov %r8, %rdi
    mov 24(%r8), %rsi
    mov %rcx, %rdx
    call store
    xor $1, %eax
    add %rax, %r11
    mov %r9, %rdi
    mov %rcx, %rsi
    and $7, %esi
    mov %rcx, %rdx
    call store
    xor $1, %eax
    add %rax, %r11
    inc %rcx
    jmp 1b
2:  mov %r11, %rax
    ret
.section .note.GNU-stack,"",@progbits
```
