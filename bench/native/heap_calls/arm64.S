#ifdef __APPLE__
#define NAME(sym) _##sym
#else
#define NAME(sym) sym
#endif
.text
.p2align 2
.globl NAME(area)
NAME(area):
    ldp x1, x2, [x0]
    cmp x1, #1
    b.ne 1f
    ldr x1, [x0, #16]
    mul x0, x1, x2
    ret
1:  mul x0, x2, x2
    ret

.globl NAME(side)
NAME(side):
    ldr x0, [x0, #8]
    ret

.globl NAME(larger)
NAME(larger):
    ldp x2, x3, [x0]
    ldp x4, x5, [x1]
    cmp x2, #1
    b.ne 1f
    ldr x2, [x0, #16]
    b 2f
1:  mov x2, x3
2:  mul x2, x2, x3
    cmp x4, #1
    b.ne 3f
    ldr x4, [x1, #16]
    b 4f
3:  mov x4, x5
4:  mul x4, x4, x5
    cmp x2, x4
    csel x0, x1, x0, lt
    ret

.globl NAME(second)
NAME(second):
    ldr x1, [x0, #16]
    cbz x1, 1f
    ldr x0, [x1, #8]
    ret
1:  mov x0, #-1
    ret

.globl NAME(linkObjects)
NAME(linkObjects):
    ldp x3, x4, [x2]
    str x1, [x0, #16]
    sub x3, x0, x3
    add x3, x4, x3, lsr #4
    ldrb w4, [x3]
    cmp w4, #1
    b.eq 1f
    ldr x0, [x0, #8]
    ret
1:  ldr x5, [x2, #16]
    mov w4, #2
    strb w4, [x3]
    str x0, [x5], #8
    str x5, [x2, #16]
    ldr x0, [x0, #8]
    ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
