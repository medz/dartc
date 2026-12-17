#ifdef __APPLE__
#define MAKE _make
#define COUNT _count
#else
#define MAKE make
#define COUNT count
#endif
.text
.p2align 4
.globl MAKE
MAKE:
  mov x2, #1
  mov x3, #24
  lsl x2, x2, x0
  madd x4, x2, x3, x1
  mov x0, x1
1:
  stp xzr, xzr, [x0]
  str xzr, [x0, #16]
  add x0, x0, #24
  cmp x0, x4
  b.ne 1b
  sub x0, x0, #24
  cmp x0, x1
  b.eq 3f
2:
  stp xzr, x1, [x0, #24]
  add x4, x1, #24
  str x4, [x0, #40]
  add x0, x0, #24
  add x1, x1, #48
  cmp x0, x1
  b.ne 2b
3:
  ret

.p2align 4
.globl COUNT
COUNT:
#ifdef FOLD
  mov x1, x0
  mov x0, #1
  ldr x1, [x1, #8]
  cbz x1, 2f
1:
  ldr x1, [x1, #8]
  add x0, x0, x0
  add x0, x0, #1
  cbnz x1, 1b
2:
  ret
#elif defined(GROUPS)
  mov x1, x0
  ldr x2, [x0, #8]
  mov x0, #1
  cbz x2, 2f
1:
  ldur x3, [x1, #-16]
  ldur x4, [x1, #-40]
  sub x1, x1, #48
  cmp x3, #0
  csel x2, x3, x2, ne
  cmp x4, #0
  csel x2, x4, x2, ne
  add x0, x0, #2
  cmp x1, x2
  b.ne 1b
2:
  ret
#else
  mov x1, x0
  mov x2, x0
  mov x0, #0
1:
  ldr x3, [x1, #8]
  cmp x3, #0
  csel x2, x3, x2, ne
  add x0, x0, #1
  cmp x1, x2
  sub x1, x1, #24
  b.ne 1b
  ret
#endif
