.bss
.balign 16
.Ltable: .zero 4112
.text
.global take, give
.p2align 2
take:
  cmp x0,#64
  b.hi .Llarge
  adrp x1,.Ltable
  add x1,x1,:lo12:.Ltable
  ldr x2,[x1]
  adds x3,x2,#1
  b.cs .Llarge
  orr x4,x3,x2
  str x4,[x1]
  bic x3,x3,x2
  rbit x3,x3
  clz x3,x3
  add x1,x1,#16
  add x0,x1,x3,lsl #6
  ret
.Llarge:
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
give:
  cbz x0,.Lreturn
  adrp x1,.Ltable
  add x1,x1,:lo12:.Ltable
  sub x2,x0,x1
  sub x2,x2,#16
  cmp x2,#4096
  b.hs .Lmapped
  ldr x3,[x1]
  lsr x2,x2,#6
  mov x4,#1
  lsl x4,x4,x2
  bic x3,x3,x4
  str x3,[x1]
  ret
.Lmapped:
  ldr x1,[x0,#-16]!
  mov x8,#215
  svc #0
.Lreturn:
  ret
.section .note.GNU-stack,"",%progbits
