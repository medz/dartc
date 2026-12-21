.text
.p2align 2
.globl transfer
.type transfer,%function
transfer:
  mov x3,x0
#if FILL
  dup v0.16b,w1
#endif
  cmp x2,#32
  b.lo 2f
1:
#if FILL
  stp q0,q0,[x3],#32
#else
  ldp q0,q1,[x1],#32
  stp q0,q1,[x3],#32
#endif
  sub x2,x2,#32
  cmp x2,#32
  b.hs 1b
2:
  tbz x2,#4,3f
#if !FILL
  ldr q0,[x1],#16
#endif
  str q0,[x3],#16
3:
  tbz x2,#3,4f
#if !FILL
  ldr d0,[x1],#8
#endif
  str d0,[x3],#8
4:
  tbz x2,#2,5f
#if !FILL
  ldr s0,[x1],#4
#endif
  str s0,[x3],#4
5:
  tbz x2,#1,6f
#if !FILL
  ldr h0,[x1],#2
#endif
  str h0,[x3],#2
6:
  tbz x2,#0,7f
#if !FILL
  ldr b0,[x1]
#endif
  str b0,[x3]
7:
  ret
.size transfer,.-transfer
.section .note.GNU-stack,"",@progbits
