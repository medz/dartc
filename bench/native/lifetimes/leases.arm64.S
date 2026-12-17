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
