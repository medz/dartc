#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2

.macro save
  stp x29,x30,[sp,#-64]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  stp x21,x22,[sp,#32]
  stp x23,x24,[sp,#48]
  mov x19,x0
  mov x20,x1
.endm
.macro restore
  ldp x23,x24,[sp,#48]
  ldp x21,x22,[sp,#32]
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#64
  ret
.endm

#ifdef WHOLE
#define Lrefill NAME(refill)
#endif
.globl NAME(build)
NAME(build):
  save
#ifndef WIDE
  mov x21,xzr
  mov x22,xzr
  cbz x20,Ldone
Lpart:
#ifdef WHOLE
  mov x23,x20
  mov x24,x20
#else
  add x23,x22,#2730
  cmp x23,x20
  csel x23,x23,x20,lt
  sub x24,x23,x22
#endif
  add x24,x24,x24,lsl #1
  lsl x24,x24,#3
  ldp x8,x9,[x19]
  add x10,x8,x24
  cmp x10,x9
  b.hi Lmore
Lready:
  str x10,[x19]
  mov x9,#1
Llink:
  add x22,x22,#1
#ifdef LINKS
  stp x9,x21,[x8]
  str x22,[x8,#16]
#else
  stp x9,x22,[x8]
  str x21,[x8,#16]
#endif
  mov x21,x8
  add x8,x8,#24
  cmp x22,x23
  b.ne Llink
#ifndef WHOLE
  cmp x22,x20
  b.ne Lpart
#endif
Ldone:
  mov x0,x21
  restore
Lmore:
  mov x0,x19
  mov x1,x24
  bl Lrefill
  ldr x8,[x19]
  add x10,x8,x24
  b Lready

#ifndef WHOLE
Lrefill:
  stp x29,x30,[sp,#-16]!
  mov x29,sp
  ldr x8,[x19,#16]
  str x21,[x8],#8
  str x8,[x19,#16]
  bl NAME(refill)
  ldr x8,[x19,#16]
  sub x8,x8,#8
  str x8,[x19,#16]
  ldp x29,x30,[sp],#16
  ret
#endif

#ifdef LINKS
.globl NAME(padded)
NAME(padded):
  save
  mov x21,xzr
  mov x22,xzr
  cbz x20,Lreturn
Lpadding:
#ifdef WHOLE
  mov x23,x20
  mov x24,x20
#else
  add x23,x22,#2048
  cmp x23,x20
  csel x23,x23,x20,lt
  sub x24,x23,x22
#endif
  lsl x24,x24,#5
  ldp x8,x9,[x19]
  add x10,x8,x24
  cmp x10,x9
  b.hi Lrequest
Lspace:
  str x10,[x19]
  mov x11,#2
  mov x12,#7
Lpadded:
  add x22,x22,#1
  stp x11,x22,[x8]
  stp x21,x12,[x8,#16]
  mov x21,x8
  add x8,x8,#32
  cmp x22,x23
  b.ne Lpadded
#ifndef WHOLE
  cmp x22,x20
  b.ne Lpadding
#endif
Lreturn:
  mov x0,x21
  restore
Lrequest:
  mov x0,x19
  mov x1,x24
  bl Lrefill
  ldr x8,[x19]
  add x10,x8,x24
  b Lspace

.globl NAME(check)
NAME(check):
  cbz x0,Lcount
Lcheck:
  ldp x0,x2,[x0,#8]
  cmp x2,x1
  b.ne Lbad
  sub x1,x1,#1
  cbnz x0,Lcheck
Lcount:
  mov x0,x1
  ret
Lbad:
  mov x0,#-1
  ret

.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x3,[x0,#8]
  ldr x4,[x0,#24]
  add x1,x1,x2
  mov x0,x3
  add x1,x1,x4
  cbnz x0,Ladd
#else
.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x0,[x0,#8]
  add x1,x1,x2
  cbnz x0,Ladd
#endif
#else
#define WIDTH 824
#define LAST 816
#ifdef __APPLE__
  adrp x24,Lfields@PAGE
  add x24,x24,Lfields@PAGEOFF
#else
  adrp x24,Lfields
  add x24,x24,:lo12:Lfields
#endif

  ldr x21,[x19,#16]
  mov x22,x21
  ldp x8,x9,[x19]
  cbz x20,Lempty
Lmake:
  add x10,x8,#WIDTH
  cmp x10,x9
  b.hi Lextend
Lfill:
  mov x11,#1
  stp x11,x20,[x8]
  add x11,x8,#16
  mov x12,x24
  .rept 25
  ldp q0,q1,[x12],#32
  stp q0,q1,[x11],#32
  .endr
  add x11,x20,x20,lsl #1
  str x11,[x8,#472]
  str xzr,[x8,#LAST]
  str x8,[x22],#8
  mov x8,x10
  subs x20,x20,#1
  b.ne Lmake
  str x8,[x19]
  str x21,[x19,#16]
  ldr x10,[x19,#24]
  mov x0,xzr
Lconnect:
  ldr x8,[x22,#-8]!
  ldrb w9,[x8,#4]
  str x0,[x8,#LAST]
  mov x0,x8
  cbnz w9,Lrecord
Lnext:
  cmp x22,x21
  b.ne Lconnect
  str x10,[x19,#24]
  restore
Lrecord:
  strb wzr,[x8,#4]
  str x8,[x10],#8
  b Lnext
Lextend:
  str x8,[x19]
  str x22,[x19,#16]
  mov x0,x19
  mov x1,#WIDTH
  bl NAME(refill)
  ldp x8,x9,[x19]
  add x10,x8,#WIDTH
  b Lfill
Lempty:
  mov x0,xzr
  restore

.globl NAME(sum)
NAME(sum):
  mov x1,xzr
  cbz x0,Lresult
Ladd:
  ldp x2,x3,[x0,#8]
  ldr x4,[x0,#472]
  ldr x5,[x0,#808]
  ldr x0,[x0,#816]
  add x2,x2,x3
  add x4,x4,x5
  add x1,x1,x4
  add x1,x1,x2
  cbnz x0,Ladd
#endif
Lresult:
  mov x0,x1
  ret
#ifdef WIDE
#ifdef __APPLE__
.const
#else
.section .rodata
#endif
.p2align 4
Lfields:
.set number,0
.rept 100
  .quad number
  .set number,number+1
.endr
#endif
#ifdef __linux__
.section .note.GNU-stack,"",%progbits
#endif
