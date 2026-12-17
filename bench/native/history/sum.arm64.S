#ifdef __APPLE__
#define SUM _runSum
#else
#define SUM runSum
#endif
.text
.p2align 2
.globl SUM
SUM:
#ifdef FIXED_FACTOR
  mov w1,#(FIXED_FACTOR & 65535)
  movk w1,#(FIXED_FACTOR >> 16),lsl #16
  mov w2,#(FIXED_BIAS & 65535)
  movk w2,#(FIXED_BIAS >> 16),lsl #16
  madd w0,w0,w1,w2
  and w0,w0,#0x7fffffff
#else
  cmp x1,#0
  b.le 2f
  mov x2,#0
  mov x3,#31
1:
  madd x0,x0,x3,x2
  add x2,x2,#1
  and x0,x0,#0x7fffffff
  cmp x2,x1
  b.lt 1b
2:
#endif
  ret
