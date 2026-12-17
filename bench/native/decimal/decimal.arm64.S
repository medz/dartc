.text
.p2align 4
#ifdef __APPLE__
.globl _parse
_parse:
#else
.globl parse
parse:
#endif
  ldrb w2,[x0]
  cmp w2,#45
  cset w3,eq
  b.eq 1f
  cmp w2,#43
  b.ne 2f
1:
  ldrb w2,[x0,#1]!
2:
  cmp w2,#48
  b.ne 3f
  ldrb w4,[x0,#1]
  orr w4,w4,#32
  cmp w4,#120
  b.ne 3f
  ldrb w2,[x0,#2]!
  mov x4,#16
  mov x5,#0x0fffffffffffffff
  mov w6,#15
  b 4f
3:
  mov x4,#10
  mov x5,#0xcccccccccccccccc
  lsr x5,x5,#4
  add w6,w3,#7
4:
  mov x7,#0
5:
  sub w8,w2,#48
  cmp w8,#9
  b.hi 8f
6:
  cmp x7,x5
  b.hi 9f
  b.lo 7f
  cmp w8,w6
  b.hi 9f
7:
  madd x7,x7,x4,x8
  ldrb w2,[x0,#1]!
  cbnz w2,5b
  cmp w3,#0
  cneg x7,x7,ne
  str x7,[x1]
  mov w0,#1
  ret
8:
  cmp x4,#16
  b.ne 9f
  orr w8,w2,#32
  sub w8,w8,#97
  cmp w8,#5
  b.hi 9f
  add w8,w8,#10
  b 6b
9:
  mov w0,#0
  ret

.p2align 2
#ifdef __APPLE__
.globl _digits
_digits:
#else
.globl digits
digits:
#endif
  mov w2,#10
  strb w2,[x1,#-1]!
  mov w3,#0xcccd
  movk w3,#0xcccc,lsl #16
1:
  umull x4,w0,w3
  lsr x4,x4,#35
  msub w0,w4,w2,w0
  add w0,w0,#48
  strb w0,[x1,#-1]!
  mov w0,w4
  cbnz w0,1b
  mov x0,x1
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
