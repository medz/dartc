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
  cmp x2, x1
  b.gt 4f
1:
  ldrb w4, [x0, x2]
  cbnz w4, 3f
  add x3, x3, #1
  add x4, x2, x2
  cmp x4, x1
  b.gt 3f
2:
  strb w5, [x0, x4]
  add x4, x4, x2
  cmp x4, x1
  b.le 2b
3:
  add x2, x2, #1
  cmp x2, x1
  b.le 1b
4:
  mov x0, x3
  ret
