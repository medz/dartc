#ifdef __APPLE__
.text
.globl _exercise
.p2align 2
_exercise:
  stp x29,x30,[sp,#-64]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  stp x21,x22,[sp,#32]
  stp x23,x24,[sp,#48]
  mov x19,x0
  mov x0,#0
  mov x1,#6
  bl _dlopen
  cbz x0,Lbad
  mov x22,x0
  adrp x1,Lmalloc@PAGE
  add x1,x1,Lmalloc@PAGEOFF
  bl _dlsym
  cbz x0,Lbad
  mov x23,x0
  mov x0,x22
  adrp x1,Lfree@PAGE
  add x1,x1,Lfree@PAGEOFF
  bl _dlsym
  cbz x0,Lbad
  mov x24,x0
  cmp x19,0
  b.le Lclose
Lnext:
  mov x0,#32
  blr x23
  mov x20,x0
  mov x0,#48
  blr x23
  mov x21,x0
  mov x0,x20
  blr x24
  mov x0,x21
  blr x24
  subs x19,x19,#1
  b.ne Lnext
Lclose:
  mov x0,x22
  bl _dlclose
  mov w0,#0
  b Ldone
Lbad:
  mov w0,#1
Ldone:
  ldp x23,x24,[sp,#48]
  ldp x21,x22,[sp,#32]
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#64
  ret
.section __TEXT,__cstring,cstring_literals
Lmalloc: .asciz "malloc"
Lfree: .asciz "free"
#else
.text
.globl exercise
.p2align 2
exercise:
  stp x29,x30,[sp,#-48]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  str x21,[sp,#32]
  mov x19,x0
  cmp x19,#0
  b.le .Ldone
.Lnext:
  mov x0,#32
  bl .Ltake
  mov x20,x0
  mov x0,#48
  bl .Ltake
  mov x21,x0
  mov x0,x20
  bl .Lgive
  mov x0,x21
  bl .Lgive
  subs x19,x19,#1
  b.ne .Lnext
.Ldone:
  mov w0,#0
  ldr x21,[sp,#32]
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#48
  ret

.Ltake:
  adds x1,x0,#16
  b.cs .Lnull
  b.mi .Lnull
  mov x0,#0
  mov x2,#3
  mov x3,#34
  mov x4,#-1
  mov x5,#0
  mov x8,#222
  svc #0
  cmn x0,#4095
  b.cs .Lnull
  str x1,[x0]
  add x0,x0,#16
  ret
.Lnull:
  mov x0,#0
  ret
.Lgive:
  cbz x0,.Lreturn
  ldr x1,[x0,#-16]!
  mov x8,#215
  svc #0
.Lreturn:
  ret
.section .note.GNU-stack,"",%progbits
#endif
