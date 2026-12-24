/* What the assembly of the notes on short texts has in common. */
#include "control.h"
#ifdef __aarch64__

.p2align 2
/* Copies x2 units from x1 to x0 and leaves x0 behind them. Up to 16 units are
   all read before the first is written. */
Lcopy:
  cmp x2, #16
  b.hi 4f
  cmp x2, #8
  b.lo 1f
  ldr x9, [x1]
  add x10, x1, x2
  ldur x10, [x10, #-8]
  str x9, [x0]
  add x0, x0, x2
  stur x10, [x0, #-8]
  ret
1:
  tbz x2, #2, 2f
  ldr w9, [x1]
  add x10, x1, x2
  ldur w10, [x10, #-4]
  str w9, [x0]
  add x0, x0, x2
  stur w10, [x0, #-4]
  ret
2:
  cbz x2, 3f
  lsr x11, x2, #1
  add x10, x1, x2
  ldrb w9, [x1]
  ldrb w12, [x1, x11]
  ldurb w10, [x10, #-1]
  strb w9, [x0]
  strb w12, [x0, x11]
  add x0, x0, x2
  sturb w10, [x0, #-1]
3:
  ret
4:
  add x10, x1, x2
  ldur q1, [x10, #-16]
  add x10, x0, x2
  sub x11, x10, #16
5:
  ldr q0, [x1], #16
  str q0, [x0], #16
  cmp x0, x11
  b.lo 5b
  str q1, [x11]
  mov x0, x10
  ret

#else

.p2align 4
/* Copies rdx units from rsi to rdi and leaves rdi behind them. Up to 16 units
   are all read before the first is written. */
.Lcopy:
  cmp $16, %rdx
  ja 4f
  cmp $8, %edx
  jb 1f
  mov (%rsi), %rax
  mov -8(%rsi,%rdx), %rcx
  mov %rax, (%rdi)
  add %rdx, %rdi
  mov %rcx, -8(%rdi)
  ret
1:
  cmp $4, %edx
  jb 2f
  mov (%rsi), %eax
  mov -4(%rsi,%rdx), %ecx
  mov %eax, (%rdi)
  add %rdx, %rdi
  mov %ecx, -4(%rdi)
  ret
2:
  test %edx, %edx
  je 3f
  mov %rdx, %r8
  shr %r8
  movzbl (%rsi), %eax
  movzbl (%rsi,%r8), %r9d
  movzbl -1(%rsi,%rdx), %ecx
  mov %al, (%rdi)
  mov %r9b, (%rdi,%r8)
  add %rdx, %rdi
  mov %cl, -1(%rdi)
3:
  ret
4:
  movups -16(%rsi,%rdx), %xmm1
  lea -16(%rdi,%rdx), %rcx
5:
  movups (%rsi), %xmm0
  movups %xmm0, (%rdi)
  add $16, %rsi
  add $16, %rdi
  cmp %rcx, %rdi
  jb 5b
  movups %xmm1, (%rcx)
  lea 16(%rcx), %rdi
  ret

#endif
