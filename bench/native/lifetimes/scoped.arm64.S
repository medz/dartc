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
