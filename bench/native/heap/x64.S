.text
.p2align 4
.globl install
install:
#ifdef MIXED
    mov %rcx, -8(%rsp)
#endif
    mov %rdx, %r8
    xor %r9d, %r9d
    xor %ecx, %ecx
    test %r8, %r8
    je .Lpublish
.Lrun:
    mov %r8, %rdx
    sub %rcx, %rdx
    mov $2730, %eax
    cmp %rax, %rdx
    cmova %rax, %rdx
    lea (%rdx,%rdx,2), %rax
    shl $3, %rax
    add %rcx, %rdx
    mov (%rdi), %r10
    lea (%r10,%rax), %r11
    cmp 8(%rdi), %r11
    ja .Lmiss
    mov %r11, (%rdi)
.Lfill:
    inc %rcx
    movq $1, (%r10)
    mov %rcx, 8(%r10)
    mov %r9, 16(%r10)
    mov %r10, %r9
    add $24, %r10
    cmp %rdx, %rcx
    jne .Lfill
    cmp %r8, %rcx
    jb .Lrun
.Lpublish:
#ifdef MIXED
    mov %rsi, %rdi
    mov %r9, %rsi
    mov -8(%rsp), %rdx
    jmp publish
#else
    mov %r9, 16(%rsi)
    mov %rsi, %rax
    sub 16(%rdi), %rax
    shr $4, %rax
    add 24(%rdi), %rax
    cmpb $1, (%rax)
    jne .Ldone
    movb $2, (%rax)
    mov 32(%rdi), %rax
    mov %rsi, (%rax)
    add $8, %rax
    mov %rax, 32(%rdi)
.Ldone:
    ret
#endif
.Lmiss:
#ifdef MIXED
    sub $16, %rsp
#endif
    push %rdi
    push %rsi
    push %r8
    push %r9
    push %rcx
    mov %r9, %rdi
    mov %rax, %rsi
    call refill
    pop %rcx
    pop %r9
    pop %r8
    pop %rsi
    pop %rdi
#ifdef MIXED
    add $16, %rsp
#endif
    jmp .Lrun
.p2align 4
.globl sum
sum:
    xor %eax, %eax
    test %rdi, %rdi
    je .Lend
.Lsum:
    add 8(%rdi), %rax
    mov 16(%rdi), %rdi
    test %rdi, %rdi
    jne .Lsum
.Lend:
    ret
.section .note.GNU-stack,"",@progbits
