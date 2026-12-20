#ifdef __APPLE__
#define PARSE _parse
#else
#define PARSE parse
#endif
.text
.p2align 2
.globl PARSE
PARSE:
  mov x7, #0
  ldrb w3, [x0]
  cmp w3, #45
  cset w4, eq
  b.eq 1f
  cmp w3, #43
  b.ne 2f
1:
  ldrb w3, [x0, #1]!
2:
  cmp w3, #48
  b.ne 3f
  ldrb w5, [x0, #1]
  orr w5, w5, #32
  cmp w5, #120
  b.eq 6f
3:
  mov x5, #0xcccccccccccccccc
  lsr x5, x5, #4
  add w6, w4, #7
4:
  sub w3, w3, #48
  cmp w3, #9
  b.hi 10f
  cmp x7, x5
  b.lo 5f
  b.hi 10f
  cmp w3, w6
  b.hi 10f
5:
  add x7, x7, x7, lsl #2
  add x7, x3, x7, lsl #1
  ldrb w3, [x0, #1]!
  cbnz w3, 4b
  b 9f
6:
  ldrb w3, [x0, #2]!
7:
  lsr x5, x7, #60
  cbnz x5, 10f
  sub w5, w3, #48
  cmp w5, #9
  b.ls 8f
  orr w5, w3, #32
  sub w5, w5, #97
  cmp w5, #5
  b.hi 10f
  add w5, w5, #10
8:
  orr x7, x5, x7, lsl #4
  ldrb w3, [x0, #1]!
  cbnz w3, 7b
9:
  cmp w4, #0
  cneg x7, x7, ne
  str x7, [x1]
  mov w0, #1
  ret
10:
  mov w0, #0
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
