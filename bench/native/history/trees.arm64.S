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
  cbnz x0, 1f
  ldr x0, [x1]
  mov w2, #1
  add x3, x0, #24
  stp x2, xzr, [x0]
  str xzr, [x0, #16]
  str x3, [x1]
  ret
1:
  stp x29, x30, [sp, #-48]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  str x21, [sp, #32]
  sub x19, x0, #1
  mov x20, x1
  mov x0, x19
  bl MAKE
  mov x21, x0
  mov x0, x19
  mov x1, x20
  bl MAKE
  ldr x1, [x20]
  mov w2, #1
  add x3, x1, #24
  stp x2, x21, [x1]
  str x0, [x1, #16]
  str x3, [x20]
  mov x0, x1
  ldr x21, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #48
  ret

.p2align 4
.globl COUNT
COUNT:
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  mov x19, #0
1:
  ldp x0, x20, [x0, #8]
  add x19, x19, #1
  cbz x0, 2f
  cbz x20, 2f
  bl COUNT
  add x19, x19, x0
  mov x0, x20
  b 1b
2:
  mov x0, x19
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #32
  ret
