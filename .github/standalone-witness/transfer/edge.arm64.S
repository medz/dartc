.text
.p2align 2
.globl move_bytes
.type move_bytes,%function
move_bytes:
  sub x4,x0,x1
  cbz x4,9f
  subs x5,x2,#32
  b.lo 3f
  cmp x4,x2
  add x4,x1,x5
  add x6,x0,x5
  b.lo 1f
  ldp q2,q3,[x4]
  mov x3,x0
0:ldp q0,q1,[x1],#32
  stp q0,q1,[x3],#32
  subs x5,x5,#32
  b.hi 0b
  stp q2,q3,[x6]
9:ret
1:ldp q2,q3,[x1]
2:ldp q0,q1,[x4],#-32
  stp q0,q1,[x6],#-32
  subs x5,x5,#32
  b.hi 2b
  stp q2,q3,[x0]
  ret
3:cbz x2,9b
  cmp x4,x2
  mov x5,#1
  cneg x5,x5,lo
  sub x3,x2,#1
  csel x3,x3,xzr,lo
4:ldrb w4,[x1,x3]
  strb w4,[x0,x3]
  add x3,x3,x5
  sub x2,x2,#1
  cbnz x2,4b
  ret
.size move_bytes,.-move_bytes
.section .note.GNU-stack,"",%progbits
