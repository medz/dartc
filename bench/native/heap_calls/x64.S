.text
.p2align 4
.globl area
area:
    mov 8(%rdi), %rax
    cmpq $1, (%rdi)
    jne 1f
    imul 16(%rdi), %rax
    ret
1:  imul %rax, %rax
    ret

.globl side
side:
    mov 8(%rdi), %rax
    ret

.globl larger
larger:
    mov 8(%rdi), %rcx
    mov 8(%rsi), %rdx
    cmpq $1, (%rdi)
    jne 1f
    imul 16(%rdi), %rcx
    jmp 2f
1:  imul %rcx, %rcx
2:  cmpq $1, (%rsi)
    jne 3f
    imul 16(%rsi), %rdx
    jmp 4f
3:  imul %rdx, %rdx
4:  mov %rdi, %rax
    cmp %rdx, %rcx
    cmovl %rsi, %rax
    ret

.globl second
second:
    mov 16(%rdi), %rcx
    test %rcx, %rcx
    je 1f
    mov 8(%rcx), %rax
    ret
1:  mov $-1, %rax
    ret

.globl linkObjects
linkObjects:
    mov %rdi, %rcx
    mov %rsi, 16(%rdi)
    sub (%rdx), %rcx
    shr $4, %rcx
    add 8(%rdx), %rcx
    cmpb $1, (%rcx)
    je 1f
    mov 8(%rdi), %rax
    ret
1:  movb $2, (%rcx)
    mov 16(%rdx), %rcx
    mov %rdi, (%rcx)
    addq $8, 16(%rdx)
    mov 8(%rdi), %rax
    ret
.section .note.GNU-stack,"",@progbits
