// Linux AArch64. A read-only call samples the order word just once
// before returning. Only the contended case needs to preserve its result.
#define NAME(s) s
.text
.hidden gate
.p2align 2
.macro address
  adrp x9,gate
  add x9,x9,:lo12:gate
.endm
.macro publish
  address
  ldar w10,[x9]
  cbnz w10,.Lwait
  ret
.endm
.macro choose label
.globl \label
\label:
  adds x0,x0,x1
  csel x0,x1,x0,mi
  publish
.endm
choose step
choose call_step

.globl direct_sum
direct_sum:
  add x0,x0,x1
  publish
.globl record_sum
record_sum:
  add x0,x0,x1
  publish
.globl narrow_step
narrow_step:
  add w0,w0,w1
  publish
.Lwait:
  stp x0,x30,[sp,#-16]!
  bl .Lacquire
  bl .Lrelease
  ldp x0,x30,[sp],#16
  ret

.Lacquire:
  address
  mov w1,#1
1:ldaxr w2,[x9]
  cbnz w2,.Lclaim
  stxr w3,w1,[x9]
  cbnz w3,1b
  ret
.Lclaim:
  address
  mov w2,#2
1:ldaxr w3,[x9]
  stxr w4,w2,[x9]
  cbnz w4,1b
  cbz w3,.Ldone_lock
  mov x0,x9
  mov w1,#128
  mov x3,#0
  mov x8,#98
  svc #0
  cbz x0,.Lclaim
  cmn x0,#4
  b.eq .Lclaim
  cmn x0,#11
  b.eq .Lclaim
  b Lfailed
.Lrelease:
  address
1:ldxr w1,[x9]
  stlxr w2,wzr,[x9]
  cbnz w2,1b
  cmp w1,#2
  b.ne .Ldone_lock
  mov x0,x9
  mov w1,#129
  mov w2,#1
  mov x3,#0
  mov x8,#98
  svc #0
  tbnz x0,#63,Lfailed
.Ldone_lock:
  ret

.macro list_entry
  stp x29,x30,[sp,#-32]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  mov x19,x0
  bl .Lacquire
  mov x0,x19
  bl Lsum
.endm
.globl list_sum
list_sum:
  list_entry
  mov x19,x0
  b .Lfinish
.globl list_sums
list_sums:
  list_entry
  mov x20,x0
  add x0,x19,#1
  bl Lsum
  add x19,x0,x20
.Lfinish:
  bl .Lrelease
  mov x0,x19
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#32
  ret
