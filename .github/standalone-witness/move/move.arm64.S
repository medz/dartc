#ifdef __APPLE__
#define MOVE _move_bytes
#else
#define MOVE move_bytes
#endif
.text
.p2align 2
.globl MOVE
MOVE:
  sub x4,x0,x1
  mov x3,x0
  cmp x4,x2
  b.hs 3f
  add x1,x1,x2
  add x3,x3,x2
  cmp x2,#32
  b.lo 2f
1:
  ldp q0,q1,[x1,#-32]!
  stp q0,q1,[x3,#-32]!
  sub x2,x2,#32
  cmp x2,#32
  b.hs 1b
2:
  cbz x2,6f
  ldrb w4,[x1,#-1]!
  strb w4,[x3,#-1]!
  sub x2,x2,#1
  b 2b
3:
  cmp x2,#32
  b.lo 5f
4:
  ldp q0,q1,[x1],#32
  stp q0,q1,[x3],#32
  sub x2,x2,#32
  cmp x2,#32
  b.hs 4b
5:
  cbz x2,6f
  ldrb w4,[x1],#1
  strb w4,[x3],#1
  sub x2,x2,#1
  b 5b
6:
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
