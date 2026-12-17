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
  mov x4, #-1
  mov x5, #1
  sub x6, x1, #63
#ifdef TRIANGLE
  mov w15, #0xf333
  movk w15, #0xb504, lsl #16
#endif
1:
  cmp x2, x1
  b.gt 10f
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  lsl x9, x4, x2
  and x2, x2, #-64
  bics x8, x9, x8
  b.ne 3f
2:
  add x2, x2, #64
  cmp x2, x1
  b.gt 10f
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  mvn x8, x8
  cbz x8, 2b
3:
  rbit x8, x8
  clz x8, x8
  add x2, x2, x8
  subs x7, x1, x2
  b.lt 10f
#ifdef TRIANGLE
  cmp x2, x15
  b.gt 11f
  mul x9, x2, x2
  cmp x9, x1
  b.gt 11f
  add x3, x3, #1
  cmp x2, #2
  lsl x8, x2, #1
  csel x16, x2, x8, eq
  sub x7, x1, x16
  lsl x8, x16, #1
#define STEP x16
#else
  lsl x8, x2, #1
  cmp x8, x1
  b.gt 11f
  add x3, x3, #1
  mov x9, x8
#define STEP x2
#endif
  cmp STEP, #56
  b.gt 6f
  mov x10, #0
  mov x11, #0
4:
  lsl x12, x5, x10
  orr x11, x11, x12
  add x10, x10, STEP
  cmp x10, #56
  b.le 4b
  cmp x9, x6
  b.gt 6f
5:
  lsr x12, x9, #3
  ldr x13, [x0, x12]
  and x14, x9, #7
  lsl x14, x11, x14
  orr x13, x13, x14
  str x13, [x0, x12]
  add x9, x9, x10
  cmp x9, x6
  b.le 5b
6:
  cmp x9, x7
  b.gt 8f
7:
  lsr x10, x9, #6
  add x11, x9, STEP
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x9
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
  lsr x10, x11, #6
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x11
  add x9, x9, x8
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
  cmp x9, x7
  b.le 7b
8:
  cmp x9, x1
  b.gt 9f
  lsr x10, x9, #6
  ldr x12, [x0, x10, lsl #3]
  lsl x13, x5, x9
  orr x12, x12, x13
  str x12, [x0, x10, lsl #3]
9:
  add x2, x2, #1
  b 1b
10:
  mov x0, x3
  ret
11:
  add x3, x3, x7
  add x3, x3, #1
  lsr x7, x2, #6
  ldr x8, [x0, x7, lsl #3]
  lsr x8, x8, x2
  fmov d0, x8
  cnt v0.8b, v0.8b
  addv b0, v0.8b
  umov w9, v0.b[0]
  sub x3, x3, x9
  add x7, x7, #1
  lsr x10, x1, #6
  cmp x7, x10
  b.ge 13f
12:
  lsl x11, x7, #3
  ldr q0, [x0, x11]
  add x7, x7, #2
  cnt v0.16b, v0.16b
  addv b0, v0.16b
  umov w9, v0.b[0]
  sub x3, x3, x9
  cmp x7, x10
  b.lt 12b
13:
  b.gt 10b
  ldr d0, [x0, x7, lsl #3]
  cnt v0.8b, v0.8b
  addv b0, v0.8b
  umov w9, v0.b[0]
  sub x0, x3, x9
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
