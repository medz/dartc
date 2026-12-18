#ifdef __APPLE__
#define NAME(sym) _##sym
#else
#define NAME(sym) sym
#endif
.text
.p2align 2
.globl NAME(install)
NAME(install):
#ifdef MIXED
    mov x8, x3
#endif
    mov x3, #0
    mov x4, #0
    cbz x2, Lpublish
Lrun:
    sub x9, x2, x4
    mov x10, #2730
    cmp x9, x10
    csel x9, x9, x10, lo
    add x6, x4, x9
    mov x7, #24
    mul x9, x9, x7
    ldp x5, x10, [x0]
    add x11, x5, x9
    cmp x11, x10
    b.hi Lmiss
    str x11, [x0]
    mov x7, #1
    sub x10, x6, x4
    tbz x10, #0, Lpair
    add x4, x4, #1
    stp x7, x4, [x5]
    str x3, [x5, #16]
    mov x3, x5
    add x5, x5, #24
    cmp x4, x6
    b.eq Lnext
Lpair:
    add x4, x4, #1
    stp x7, x4, [x5]
    stp x3, x7, [x5, #16]
    add x4, x4, #1
    stp x4, x5, [x5, #32]
    add x3, x5, #24
    add x5, x5, #48
    cmp x4, x6
    b.ne Lpair
Lnext:
    cmp x4, x2
    b.lo Lrun
Lpublish:
#ifdef MIXED
    mov x0, x1
    mov x1, x3
    mov x2, x8
    b NAME(publish)
#else
    str x3, [x1, #16]
    ldp x4, x5, [x0, #16]
    sub x4, x1, x4
    add x5, x5, x4, lsr #4
    ldrb w6, [x5]
    cmp w6, #1
    b.ne Ldone
    mov w6, #2
    strb w6, [x5]
    ldr x4, [x0, #32]
    str x1, [x4], #8
    str x4, [x0, #32]
Ldone:
    ret
#endif
Lmiss:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x8, [sp, #48]
    mov x0, x3
    mov x1, x9
    bl NAME(refill)
    ldp x4, x8, [sp, #48]
    ldp x2, x3, [sp, #32]
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #64
    b Lrun
.globl NAME(sum)
NAME(sum):
    mov x1, #0
    cbz x0, Lreturn
Lsum:
    ldp x2, x0, [x0, #8]
    add x1, x1, x2
    cbnz x0, Lsum
Lreturn:
    mov x0, x1
    ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
