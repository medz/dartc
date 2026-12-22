#ifdef __APPLE__
#define NAME(x) _##x
#else
#define NAME(x) x
#endif
.text
.p2align 2
#ifdef WORKERS
.globl NAME(mix)
NAME(mix):
  cmp x0,#0
  b.le 2f
1:add x1,x1,x1,lsl #1
  add x1,x1,#1
  and x1,x1,#255
  subs x0,x0,#1
  b.ne 1b
2:mov x0,x1
  ret
#elif defined(STATE)
.globl NAME(accrue)
NAME(accrue):
  sub x1,x1,x0
  add x0,x1,x0,lsl #5
  and x0,x0,#0xffffff
  ret
#elif defined(COLLECT)
.globl NAME(read_value)
NAME(read_value):
  cbz x0, 1f
  ldr x0,[x0,#8]
1:ret
#endif
#ifndef WORKERS
.globl NAME(run)
NAME(run):
#if defined(STATE) || defined(COLLECT)
  stp x29,x30,[sp,#-64]!
  mov x29,sp
  stp x19,x20,[sp,#16]
  stp x21,x22,[sp,#32]
  mov x19,x0
  mov x20,#0
  mov x21,#0
#ifdef COLLECT
  str x23,[sp,#48]
  mov x22,#0
#endif
  cmp x19,#0
  b.le 3f
2:
#ifdef STATE
  mov x0,x20
  bl NAME(step)
  add x21,x21,x0
  add x20,x20,#1
#else
  tst x20,#63
  csel x23,xzr,x22,eq
  mov x0,x23
  add x20,x20,#1
  mov x1,x20
  bl NAME(push)
  mov x22,x0
  ldr x0,[x22,#8]
  add x21,x21,x0
  cbz x23,4f
  ldr x1,[x23,#8]
  add x21,x21,x1
4:
#endif
  cmp x20,x19
  b.lt 2b
3:mov x0,x21
#ifdef COLLECT
  ldr x23,[sp,#48]
#endif
  ldp x19,x20,[sp,#16]
  ldp x21,x22,[sp,#32]
  ldp x29,x30,[sp],#64
  ret
#else
  mov x1,#17
  mov x2,#0
  mov x3,#0
  cmp x0,#0
  b.le 3f
2:sub x4,x2,x1
  add x1,x4,x1,lsl #5
  and x1,x1,#0xffffff
  add x3,x3,x1
  add x2,x2,#1
  cmp x2,x0
  b.lt 2b
3:add x0,x1,x3
  ret
#endif
#endif
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
