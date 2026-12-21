.text
.p2align 2
.globl move_bytes
.type move_bytes,%function
move_bytes:
  mov x3,x0
  sub x4,x0,x1
  cbz x4,6f
  cmp x4,x2
  b.hs 3f
  add x3,x3,x2
  add x1,x1,x2
0:and x5,x3,#15
  cbnz x5,2f
1:cmp x2,#32
  b.lo 2f
  ldp q0,q1,[x1,#-32]!
  stp q0,q1,[x3,#-32]!
  sub x2,x2,#32
  b 1b
2:cbz x2,7f
  ldrb w4,[x1,#-1]!
  strb w4,[x3,#-1]!
  sub x2,x2,#1
  b 0b
7:ret
3:and x5,x3,#15
  cbnz x5,5f
4:cmp x2,#32
  b.lo 5f
  ldp q0,q1,[x1],#32
  stp q0,q1,[x3],#32
  sub x2,x2,#32
  b 4b
5:cbz x2,6f
  ldrb w4,[x1],#1
  strb w4,[x3],#1
  sub x2,x2,#1
  b 3b
6:ret
.size move_bytes,.-move_bytes
.section .note.GNU-stack,"",%progbits
