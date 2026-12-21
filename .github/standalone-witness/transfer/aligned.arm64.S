.text
.p2align 2
.globl move_bytes
.type move_bytes,%function
move_bytes:
  sub x4,x0,x1
  cbz x4,9f
  subs x3,x2,#16
  b.lo 3f
  ldr q0,[x1]
  ldr q1,[x1,x3]
  and x5,x0,#15
  add x6,x5,x3
  and x6,x6,#-16
  cbz x6,2f
  mov x7,#16
  cmp x4,x2
  csel x8,x7,x6,hs
  sub x8,x8,x5
  cneg x7,x7,lo
1:ldr q2,[x1,x8]
  str q2,[x0,x8]
  add x8,x8,x7
  subs x6,x6,#16
  b.ne 1b
2:str q0,[x0]
  str q1,[x0,x3]
9:ret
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
