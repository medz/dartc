#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2
#ifdef PROPERTIES
.globl NAME(lookup)
NAME(lookup):
  cbz x0, 2f
#ifdef REUSE
  mov x3, xzr
#endif
1:
  ldr x2, [x0]
  cmp x2, x1
  b.eq 2f
#ifdef REUSE
  cmp x2, #0
  csel x3, x0, x3, eq
#endif
  ldr x0, [x0, #16]
  cbnz x0, 1b
#ifdef REUSE
  mov x0, x3
#endif
2:
  ret
#else
#ifdef EVENTS
.globl NAME(detach)
NAME(detach):
  mov x2, x0
  mov x3, xzr
  cbz x2, 5f
1:
  ldp x4, x5, [x2]
  cmp x4, x1
  b.ne 3f
  cbz x3, 2f
  str x5, [x3, #8]
  b 4f
2:
  mov x0, x5
  b 4f
3:
  mov x3, x2
4:
  mov x2, x5
  cbnz x2, 1b
5:
  ret
#endif

.globl NAME(respond)
NAME(respond):
  cmp x0, #0
  csel x1, x0, xzr, gt
  add x0, x0, x1
  ret
#endif
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
