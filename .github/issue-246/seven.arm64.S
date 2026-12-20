#ifdef __APPLE__
#define NAME(s) _##s
#else
#define NAME(s) s
.hidden gate
#endif
.text
.p2align 2

.macro mutex
#ifdef __APPLE__
  adrp x0, _gate@PAGE
  add x0, x0, _gate@PAGEOFF
#else
  adrp x0, gate
  add x0, x0, :lo12:gate
#endif
.endm

// Preserve the two inputs across the platform call. Use the same mutex
// for the arithmetic exports and the two list exports.
.macro acquire
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  mov x19, x0
  mov x20, x1
  mutex
  bl NAME(pthread_mutex_lock)
.endm

.globl NAME(step)
NAME(step):
  acquire
  b Lchoose
.globl NAME(call_step)
NAME(call_step):
  acquire
Lchoose:
  adds x19, x19, x20
  csel x19, x20, x19, mi
  b Lrelease
.globl NAME(direct_sum)
NAME(direct_sum):
  acquire
  add x19, x19, x20
  b Lrelease
.globl NAME(record_sum)
NAME(record_sum):
  acquire
  add x19, x19, x20
  b Lrelease
.globl NAME(narrow_step)
NAME(narrow_step):
  acquire
  add w19, w19, w20
  b Lrelease
.globl NAME(list_sum)
NAME(list_sum):
  acquire
  mov x0, x19
  bl Lsum
  mov x19, x0
  b Lrelease
.globl NAME(list_sums)
NAME(list_sums):
  acquire
  mov x0, x19
  bl Lsum
  mov x20, x0
  add x0, x19, #1
  bl Lsum
  add x19, x20, x0
Lrelease:
  mutex
  bl NAME(pthread_mutex_unlock)
  mov x0, x19
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #32
  ret

// Build the linked nodes from low to high addresses, then traverse links.
Lsum:
  cmp x0, #0
  b.le Lempty
  lsr x1, x0, #60
  cbnz x1, Lfailed
  stp x29, x30, [sp, #-32]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  mov x19, x0
  lsl x0, x0, #4
  bl NAME(malloc)
  cbz x0, Lfailed
  mov x1, x0
  mov x2, #0
  mov x3, #0
Lbuild:
  add x3, x3, #1
  stp x3, x2, [x1]
  mov x2, x1
  add x1, x1, #16
  cmp x3, x19
  b.ne Lbuild
  mov x20, #0
Lwalk:
  ldp x3, x2, [x2]
  add x20, x20, x3
  cbnz x2, Lwalk
  bl NAME(free)
  mov x0, x20
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #32
  ret
Lempty:
  mov x0, #0
  ret
Lfailed:
  bl NAME(abort)
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
