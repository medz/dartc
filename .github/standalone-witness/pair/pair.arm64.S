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
  bl take
  mov x20,x0
  mov x0,#48
  bl take
  mov x21,x0
  mov x0,x20
  bl give
  mov x0,x21
  bl give
  subs x19,x19,#1
  b.ne .Lnext
.Ldone:
  mov w0,#0
  ldr x21,[sp,#32]
  ldp x19,x20,[sp,#16]
  ldp x29,x30,[sp],#48
  ret
.section .note.GNU-stack,"",%progbits
#endif
