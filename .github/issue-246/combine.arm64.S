#ifdef __APPLE__
#define COMBINE _combine
#else
#define COMBINE combine
#endif
.text
.p2align 2
.globl COMBINE
COMBINE:
#ifdef SELECT
  adds x0, x0, x1
  csel x0, x1, x0, mi
#else
  add x0, x0, x1
#endif
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
