#ifdef __APPLE__
#define SIEVE _sieve
#else
#define SIEVE sieve
#endif
.text
.p2align 4
.globl SIEVE
SIEVE:
  mov x2, #2
  mov x3, #0
  mov w5, #1
  mov x6, #0x0101010101010101
  sub x7, x1, #7
1:
  cmp x2, x7
  b.gt 5f
  ldr x4, [x0, x2]
  bic x4, x6, x4
  cbnz x4, 2f
  add x2, x2, #8
  b 1b
2:
  rbit x4, x4
  clz x4, x4
  add x2, x2, x4, lsr #3
3:
#ifdef PAIRS
  add x8, x2, x2
  cmp x8, x1
  b.gt 8f
  add x3, x3, #1
  mov x4, x8
#ifdef MASKS
  cmp x2, #4
  b.gt 15f
  mov x12, #16
  mov x10, #0x0000000100000001
  b.eq 11f
  cmp x2, #2
  mov x10, #0x0001000100010001
  b.eq 11f
  mov x12, #18
  mov x10, #1
  orr x10, x10, x10, lsl #24
  orr x10, x10, x10, lsl #48
  lsl x11, x10, #8
  b 12f
11:
  mov x11, x10
12:
  sub x13, x1, #15
  cmp x4, x13
  b.gt 15f
13:
  add x14, x0, x4
  ldp x9, x15, [x14]
  add x4, x4, x12
  orr x9, x9, x10
  orr x15, x15, x11
  stp x9, x15, [x14]
  cmp x4, x13
  b.le 13b
  cmp x4, x1
  b.gt 6f
15:
#endif
  add x9, x4, x2
  cmp x9, x1
  b.gt 10f
4:
  strb w5, [x0, x4]
  strb w5, [x0, x9]
  add x4, x4, x8
  add x9, x9, x8
  cmp x9, x1
  b.le 4b
  cmp x4, x1
  b.gt 6f
10:
  strb w5, [x0, x4]
#else
  add x3, x3, #1
  add x4, x2, x2
  cmp x4, x1
  b.gt 6f
4:
  strb w5, [x0, x4]
  add x4, x4, x2
  cmp x4, x1
  b.le 4b
#endif
6:
  add x2, x2, #1
  b 1b
5:
  cmp x2, x1
  b.gt 7f
  ldrb w4, [x0, x2]
  cbz w4, 3b
  add x2, x2, #1
  b 5b
#ifdef PAIRS
8:
  sub x4, x1, x2
  add x3, x3, x4
  add x3, x3, #1
9:
  cmp x2, x7
  b.gt 10f
  ldr x4, [x0, x2]
  add x2, x2, #8
  mul x4, x4, x6
  sub x3, x3, x4, lsr #56
  b 9b
10:
  cmp x2, x1
  b.gt 7f
  ldrb w4, [x0, x2]
  add x2, x2, #1
  sub x3, x3, x4
  b 10b
#endif
7:
  mov x0, x3
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
