.text
.p2align 2
#ifdef __APPLE__
.globl _build_and_sum
_build_and_sum:
#else
.globl build_and_sum
build_and_sum:
#endif
  mov x3, #0
  cmp x2, #0
  b.le Lempty
  mov x4, #0
  mov x5, #1
Lmake:
  cmp x0, x1
  b.eq Lfull
  add x4, x4, #1
  str x5, [x0]
  stp x4, x3, [x0, #8]
  mov x3, x0
  add x0, x0, #24
  cmp x4, x2
  b.lt Lmake
  mov x0, #0
Lread:
  ldp x4, x3, [x3, #8]
  add x0, x0, x4
  cbnz x3, Lread
  ret
Lempty:
  mov x0, #0
  ret
Lfull:
  mov x0, #-1
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
