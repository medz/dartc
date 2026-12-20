#ifdef __APPLE__
#define SQUARES _squares
#else
#define SQUARES squares
#endif
.text
.p2align 2
.globl SQUARES
SQUARES:
  // For these counts n(n+1) fits. Divide out 2 and 3 before multiplying.
  add x1, x0, #1
  mul x1, x1, x0
  lsr x1, x1, #1
  lsl x2, x0, #1
  add x2, x2, #1
  mov x3, #3
  udiv x4, x1, x3
  msub x5, x4, x3, x1
  udiv x6, x2, x3
  cmp x5, #0
  csel x1, x4, x1, eq
  csel x2, x2, x6, eq
  mul x0, x1, x2
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
